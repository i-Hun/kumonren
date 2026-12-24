import { mountSuspended } from '@nuxt/test-utils/runtime'
import type { VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import App from '~/app.vue'
import SideMenu from '~/components/SideMenu.vue'
import PeoplePage from '~/pages/people.vue'
import { useSessionStore } from '~/stores/session'
import type { components } from '~/types/api'
import { hubStandIn, json, refused, type Asked } from '../hubStandIn'

type Person = components['schemas']['PersonAccess']
type Routes = Parameters<typeof hubStandIn>[0]

const onlyAdministrators = 'Only an administrator decides who may enter.'

function person(name: string, changes: Partial<Person> = {}): Person {
  return {
    id: name.toLowerCase(),
    name,
    subject: `subject-of-${name.toLowerCase()}`,
    access: 'admitted',
    administrator: false,
    first_seen_at: '2026-12-24T12:00:00Z',
    ...changes,
  }
}

const ann = person('Ann', { administrator: true })
const ada = person('Ada', { access: 'waiting' })
const bob = person('Bob')

const signedIn = (administrator = true, id = 'ann') =>
  json({ person: { id, name: id }, form_key: 'key-1', administrator })
const list = (...people: Person[]) => json({ people })

/** A hub where Ann is signed in. The routes may change between requests. */
function hub(more: Routes) {
  const routes: Routes = {
    'GET /api/v1/me': [signedIn()],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    ...more,
  }
  const standIn = hubStandIn(routes)
  vi.stubGlobal('fetch', standIn.fetch)
  return { ...standIn, routes }
}

let page: VueWrapper

/** The page alone, or inside the whole application. */
async function open(people: Person[], more: Routes = {}, whole = false) {
  const standIn = hub({ 'GET /api/v1/people': [list(...people)], ...more })
  if (!whole) await useSessionStore().load()
  page = await mountSuspended(whole ? App : PeoplePage, { route: '/people' })
  await vi.waitFor(() => expect(page.text()).toContain(people[0]!.subject))
  return standIn
}

/** A button of the page by its accessible name. */
function button(name: string) {
  return page.findAll('button').find((one) => (one.attributes('aria-label') ?? one.text()) === name)
}

/** The dialog lives outside the page, at the end of the document. */
function dialog() {
  return document.querySelector('[role="dialog"]')
}

async function answerDialog(name: string) {
  await vi.waitFor(() => expect(dialog()).not.toBeNull())
  const found = [...dialog()!.querySelectorAll('button')].find((one) => one.textContent === name)
  found!.click()
  await vi.waitFor(() => expect(dialog()).toBeNull())
}

const changesOf = (asked: Asked[]) => asked.filter(({ method }) => method !== 'GET')

afterEach(() => {
  page?.unmount()
  // The store outlives a test.
  useSessionStore().$patch({ status: 'unknown', person: null, pagesOf: null, administrator: false })
  vi.unstubAllGlobals()
})

describe('people', () => {
  it('shows who waits first and lets them in with the form key', async () => {
    const { asked, to } = await open([ada, ann], {
      'PUT /api/v1/people/ada/access': [json({ ...ada, access: 'admitted' })],
    })

    expect(page.findAll('h2').map((one) => one.text())).toEqual([
      'Waiting for you (1)',
      'Everybody else',
    ])
    expect(page.text()).toContain('Asked on December 24, 2026')
    expect(page.find('time').attributes('datetime')).toBe(ada.first_seen_at)
    await button('Let in Ada')!.trigger('click')

    await vi.waitFor(() => expect(page.find('[role="status"]').text()).toBe('Ada may sign in now.'))
    expect(page.findAll('h2')).toEqual([])
    expect(button('Shut out Ada')).toBeDefined()
    const [sent] = changesOf(asked)
    expect(sent!.headers.get('x-form-key')).toBe('key-1')
    expect(sent!.body).toEqual({ admitted: true })
    expect(to('GET', '/api/v1/people')).toHaveLength(1)
  })

  it('sends nothing when shutting out is cancelled', async () => {
    const { asked } = await open([ann, bob])

    await button('Shut out Bob')!.trigger('click')
    await vi.waitFor(() => expect(dialog()?.textContent).toContain('Shut out Bob?'))
    expect(dialog()!.textContent).toContain('the roles do not come back')
    await answerDialog('Cancel')

    expect(changesOf(asked)).toEqual([])
  })

  it('shuts a person out after the question', async () => {
    const { asked } = await open([ann, bob], {
      'PUT /api/v1/people/bob/access': [json({ ...bob, access: 'shut_out' })],
    })

    await button('Shut out Bob')!.trigger('click')
    await answerDialog('Shut out')

    await vi.waitFor(() => expect(page.find('[role="status"]').text()).toBe('Bob is shut out.'))
    expect(changesOf(asked).map((request) => request.body)).toEqual([{ admitted: false }])
    expect(button('Let in again Bob')).toBeDefined()
    expect(button('Shut out Bob')).toBeUndefined()
  })

  it('lets a person in again without a question', async () => {
    const { asked } = await open([ann, { ...bob, access: 'shut_out' }], {
      'PUT /api/v1/people/bob/access': [json(bob)],
    })

    await button('Let in again Bob')!.trigger('click')

    await vi.waitFor(() => expect(button('Shut out Bob')).toBeDefined())
    expect(changesOf(asked)[0]!.body).toEqual({ admitted: true })
  })

  it('makes every other button wait while a change runs', async () => {
    let answer = (_: Response) => {}
    const held = new Promise<Response>((resolve) => (answer = resolve))
    const { asked } = await open([ada, ann, bob], { 'PUT /api/v1/people/ada/access': [() => held] })

    await button('Let in Ada')!.trigger('click')
    await vi.waitFor(() => expect(changesOf(asked)).toHaveLength(1))

    expect(button('Shut out Ada')!.attributes('disabled')).toBeDefined()
    expect(button('Shut out Bob')!.attributes('disabled')).toBeDefined()
    // The spinner is on the pressed button only.
    expect(button('Let in Ada')!.find('svg').exists()).toBe(true)
    expect(button('Shut out Ada')!.find('svg').exists()).toBe(false)
    answer(json({ ...ada, access: 'admitted' })())
    await vi.waitFor(() => expect(button('Shut out Bob')!.attributes('disabled')).toBeUndefined())
    expect(changesOf(asked)).toHaveLength(1)
  })

  it('keeps the only administrator and says why', async () => {
    const { to } = await open([ann, bob], {
      'PUT /api/v1/people/ann/access': [refused('last_administrator', 409)],
    })

    await button('Shut out Ann')!.trigger('click')
    await vi.waitFor(() => expect(dialog()?.textContent).toContain('You are signed out at once'))
    await answerDialog('Shut out')

    await vi.waitFor(() =>
      expect(page.find('[role="alert"]').text()).toBe(
        'You are the only administrator. Appoint another one first.',
      ),
    )
    expect(button('Shut out Ann')).toBeDefined()
    await vi.waitFor(() => expect(to('GET', '/api/v1/people')).toHaveLength(2))
    expect(page.find('[role="alert"]').exists()).toBe(true)
  })

  it('shows no list to somebody who is not an administrator and asks for none', async () => {
    const { asked } = hub({ 'GET /api/v1/me': [signedIn(false)] })
    await useSessionStore().load()

    page = await mountSuspended(PeoplePage)

    await vi.waitFor(() => expect(page.text()).toContain(onlyAdministrators))
    expect(page.findAll('li')).toHaveLength(0)
    expect(asked.map((request) => request.path)).toEqual(['/api/v1/me'])
  })

  it('takes the list away when the right is gone meanwhile', async () => {
    await open([ann, bob], {
      'PUT /api/v1/people/bob/access': [refused('forbidden', 403)],
      'GET /api/v1/people': [list(ann, bob), refused('forbidden', 403)],
    })

    await button('Shut out Bob')!.trigger('click')
    await answerDialog('Shut out')

    await vi.waitFor(() => expect(page.find('[role="alert"]').text()).toBe(onlyAdministrators))
    expect(page.findAll('li')).toHaveLength(0)
  })

  it('ends signed out after shutting oneself out', async () => {
    const { routes } = await open([ann, bob], {}, true)
    // The session is alive until the hub makes the change.
    routes['PUT /api/v1/people/ann/access'] = [
      () => {
        routes['GET /api/v1/me'] = [refused('unauthorized', 401)]
        return json({ ...ann, access: 'shut_out', administrator: false })()
      },
    ]

    await button('Shut out Ann')!.trigger('click')
    await answerDialog('Shut out')

    await vi.waitFor(() => expect(page.text()).toContain('Local access token'))
    expect(page.text()).not.toContain('Bob')
  })

  it('reads the list again when the person is back after the session ended', async () => {
    const { routes, to } = await open([ann, bob], {}, true)
    const session = useSessionStore()
    routes['PUT /api/v1/people/bob/access'] = [refused('unauthorized', 401)]
    await button('Shut out Bob')!.trigger('click')
    await answerDialog('Shut out')
    await vi.waitFor(() => expect(page.text()).toContain('Local access token'))
    expect(to('GET', '/api/v1/people')).toHaveLength(1)

    routes['GET /api/v1/people'] = [list(ann, person('Cleo'))]
    await session.load()

    await vi.waitFor(() => expect(page.text()).toContain('subject-of-cleo'))
    expect(page.text()).not.toContain('Bob')
    expect(page.find('[role="alert"]').exists()).toBe(false)
    expect(to('GET', '/api/v1/people')).toHaveLength(2)
  })

  it('shows a name as text, never as HTML', async () => {
    await open([ann, person('<b>Eve</b>', { id: 'eve' })])

    expect(page.text()).toContain('<b>Eve</b>')
    expect(page.find('b').exists()).toBe(false)
  })

  it('offers the filter only for more than ten people', async () => {
    await open([ann, bob])

    expect(page.find('input').exists()).toBe(false)
  })

  it('finds people by name or subject in both sections', async () => {
    const others = Array.from({ length: 10 }, (_, index) => person(`Guest ${index}`))
    await open([ada, ann, ...others])
    const find = page.find('input[aria-label="Find by name or subject"]')

    await find.setValue(' ADA ')
    expect(page.findAll('li').map((row) => row.find('strong').text())).toEqual(['Ada'])
    await find.setValue('subject-of-guest 7')
    expect(page.findAll('li').map((row) => row.find('strong').text())).toEqual(['Guest 7'])
    await find.setValue('nobody like this')
    expect(page.findAll('li')).toHaveLength(0)
    expect(page.text()).toContain('Nobody was found.')
  })
})

describe('the link to the people', () => {
  it('is there for an administrator only', async () => {
    hub({ 'GET /api/v1/me': [signedIn(), signedIn(false, 'bob')] })
    const session = useSessionStore()
    await session.load()
    page = await mountSuspended(SideMenu)
    expect(page.find('a[href="/app/people"]').text()).toBe('People')

    await session.load()
    await vi.waitFor(() => expect(page.text()).toContain('bob'))
    expect(page.find('nav').text()).not.toContain('People')
  })
})
