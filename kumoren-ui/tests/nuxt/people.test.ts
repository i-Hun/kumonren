import { mountSuspended } from '@nuxt/test-utils/runtime'
import type { VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { h } from 'vue'
import { clearNuxtState } from '#imports'
import DefaultLayout from '~/layouts/default.vue'
import PeoplePage from '~/pages/people.vue'
import type { components } from '~/types/api'

type Person = components['schemas']['PersonAccess']
type Answer = { status?: number; body: unknown }
/** A function answers when the request arrives. */
type Answers = Record<string, Answer | (() => Answer | Promise<Answer>)>

interface Asked {
  method: string
  path: string
  formKey: string | null
  body: string
}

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

function signedIn(administrator = true): Answer {
  return { body: { person: { id: 'ann', name: 'Ann' }, form_key: 'key-1', administrator } }
}

/** A hub that answers from a table of `METHOD path`, and keeps what it was
 * asked. The table may change between requests. */
function hub(answers: Answers): Asked[] {
  const asked: Asked[] = []
  vi.stubGlobal('fetch', async (request: Request) => {
    const path = new URL(request.url).pathname
    asked.push({
      method: request.method,
      path,
      formKey: request.headers.get('x-form-key'),
      body: request.method === 'GET' ? '' : await request.text(),
    })
    const found = answers[`${request.method} ${path}`] ?? {
      status: 404,
      body: { error: 'unknown_person' },
    }
    const answer = typeof found === 'function' ? await found() : found
    return new Response(JSON.stringify(answer.body), {
      status: answer.status ?? 200,
      headers: { 'content-type': 'application/json' },
    })
  })
  return asked
}

let page: VueWrapper

async function open(people: Person[], answers: Answers = {}) {
  const table: Answers = {
    'GET /api/v1/me': signedIn(),
    'GET /api/v1/people': { body: { people } },
    ...answers,
  }
  const asked = hub(table)
  page = await mountSuspended(PeoplePage)
  await vi.waitFor(() => expect(page.text()).toContain(people[0]!.name))
  return { asked, table }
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

const changesOf = (asked: Asked[]) => asked.filter((request) => request.method !== 'GET')

afterEach(() => {
  page?.unmount()
  vi.unstubAllGlobals()
  clearNuxtState()
})

describe('people', () => {
  it('shows who waits first and lets them in with the form key', async () => {
    const { asked } = await open([ada, ann], {
      'PUT /api/v1/people/ada/access': { body: { ...ada, access: 'admitted' } },
    })

    expect(page.findAll('h2').map((one) => one.text())).toEqual(['Waiting for you (1)', 'People'])
    expect(page.text()).toContain('Asked on December 24, 2026')
    expect(page.find('time').attributes('datetime')).toBe(ada.first_seen_at)
    await button('Let in Ada')!.trigger('click')

    await vi.waitFor(() => expect(page.find('[role="status"]').text()).toBe('Ada may sign in now.'))
    expect(page.findAll('h2').map((one) => one.text())).toEqual(['People'])
    expect(button('Shut out Ada')).toBeDefined()
    const [sent] = changesOf(asked)
    expect(sent!.formKey).toBe('key-1')
    expect(JSON.parse(sent!.body)).toEqual({ admitted: true })
    expect(asked.filter((request) => request.path === '/api/v1/people')).toHaveLength(1)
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
      'PUT /api/v1/people/bob/access': { body: { ...bob, access: 'shut_out' } },
    })

    await button('Shut out Bob')!.trigger('click')
    await answerDialog('Shut out')

    await vi.waitFor(() => expect(page.find('[role="status"]').text()).toBe('Bob is shut out.'))
    expect(changesOf(asked).map((request) => JSON.parse(request.body))).toEqual([
      { admitted: false },
    ])
    expect(button('Let in again Bob')).toBeDefined()
    expect(button('Shut out Bob')).toBeUndefined()
  })

  it('lets a person in again without a question', async () => {
    const { asked } = await open([ann, { ...bob, access: 'shut_out' }], {
      'PUT /api/v1/people/bob/access': { body: bob },
    })

    await button('Let in again Bob')!.trigger('click')

    await vi.waitFor(() => expect(button('Shut out Bob')).toBeDefined())
    expect(JSON.parse(changesOf(asked)[0]!.body)).toEqual({ admitted: true })
  })

  it('makes every other button wait while a change runs', async () => {
    let answer = (_: Answer) => {}
    const held = new Promise<Answer>((resolve) => (answer = resolve))
    const { asked } = await open([ada, ann, bob], { 'PUT /api/v1/people/ada/access': () => held })

    await button('Let in Ada')!.trigger('click')
    await vi.waitFor(() => expect(changesOf(asked)).toHaveLength(1))

    expect(button('Shut out Ada')!.attributes('disabled')).toBeDefined()
    expect(button('Shut out Bob')!.attributes('disabled')).toBeDefined()
    // The spinner is on the pressed button only.
    expect(button('Let in Ada')!.find('svg').exists()).toBe(true)
    expect(button('Shut out Ada')!.find('svg').exists()).toBe(false)
    answer({ body: { ...ada, access: 'admitted' } })
    await vi.waitFor(() => expect(button('Shut out Bob')!.attributes('disabled')).toBeUndefined())
    expect(changesOf(asked)).toHaveLength(1)
  })

  it('keeps the only administrator and says why', async () => {
    const { asked } = await open([ann, bob], {
      'PUT /api/v1/people/ann/access': { status: 409, body: { error: 'last_administrator' } },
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
    await vi.waitFor(() =>
      expect(asked.filter((request) => request.path === '/api/v1/people')).toHaveLength(2),
    )
    expect(page.find('[role="alert"]').exists()).toBe(true)
  })

  it('shows no list to somebody who is not an administrator and asks for none', async () => {
    const asked = hub({ 'GET /api/v1/me': signedIn(false) })

    page = await mountSuspended(PeoplePage)

    await vi.waitFor(() => expect(page.text()).toContain(onlyAdministrators))
    expect(page.findAll('li')).toHaveLength(0)
    expect(asked.map((request) => request.path)).toEqual(['/api/v1/me'])
  })

  it('takes the list away when the right is gone meanwhile', async () => {
    const { table } = await open([ann, bob])
    table['PUT /api/v1/people/bob/access'] = { status: 403, body: { error: 'forbidden' } }
    table['GET /api/v1/people'] = { status: 403, body: { error: 'forbidden' } }

    await button('Shut out Bob')!.trigger('click')
    await answerDialog('Shut out')

    await vi.waitFor(() => expect(page.find('[role="alert"]').text()).toBe(onlyAdministrators))
    expect(page.findAll('li')).toHaveLength(0)
  })

  it('ends signed out after shutting oneself out', async () => {
    const { table } = await open([ann, bob])
    // The session is alive until the hub makes the change.
    table['PUT /api/v1/people/ann/access'] = () => {
      table['GET /api/v1/me'] = { status: 401, body: { error: 'unauthorized' } }
      return { body: { ...ann, access: 'shut_out', administrator: false } }
    }

    await button('Shut out Ann')!.trigger('click')
    await answerDialog('Shut out')

    await vi.waitFor(() => expect(page.text()).toContain('Sign in first'))
    expect(page.text()).not.toContain('Bob')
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
  const inLayout = () => mountSuspended(DefaultLayout, { slots: { default: () => h(PeoplePage) } })

  it('is there for an administrator, and the session is read once', async () => {
    const asked = hub({
      'GET /api/v1/me': signedIn(),
      'GET /api/v1/people': { body: { people: [ann] } },
    })

    page = await inLayout()

    await vi.waitFor(() => expect(page.find('nav').text()).toContain('People'))
    await vi.waitFor(() => expect(page.text()).toContain('subject-of-ann'))
    expect(asked.filter((request) => request.path === '/api/v1/me')).toHaveLength(1)
  })

  it('is there on a page that needs no session', async () => {
    hub({ 'GET /api/v1/me': signedIn() })

    page = await mountSuspended(DefaultLayout)

    await vi.waitFor(() => expect(page.find('nav').text()).toContain('People'))
  })

  it('is not there for anybody else', async () => {
    hub({ 'GET /api/v1/me': signedIn(false) })

    page = await inLayout()

    await vi.waitFor(() => expect(page.text()).toContain(onlyAdministrators))
    expect(page.find('nav').text()).not.toContain('People')
  })
})
