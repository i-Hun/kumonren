import { mountSuspended } from '@nuxt/test-utils/runtime'
import { DOMWrapper, flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import ConversationList from '~/components/ConversationList.vue'
import ConversationView from '~/components/ConversationView.vue'
import SideMenu from '~/components/SideMenu.vue'
import DefaultLayout from '~/layouts/default.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import {
  conversation,
  done,
  hubStandIn,
  json,
  listed,
  noAnswer,
  page,
  refused,
} from '../hubStandIn'

const list = 'GET /api/v1/sessions'
const markup = '<img src=x onerror="alert(1)"><b>bold</b>'
const mounted: VueWrapper[] = []

function start(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn(routes)
  vi.stubGlobal('fetch', hub.fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  return hub
}

async function show(component: Parameters<typeof mountSuspended>[0], options = {}) {
  const shown = await mountSuspended(component, { attachTo: document.body, ...options })
  mounted.push(shown)
  await flushPromises()
  return shown
}

/** The list as it is after its first reading. */
async function showList(options = {}) {
  await useConversationsStore().load()
  return show(ConversationList, options)
}

const body = new DOMWrapper(document.body)
const dialog = () => body.find('[role=dialog]')
const buttonIn = (within: { findAll: typeof body.findAll }, text: string) =>
  within.findAll('button').find((button) => button.text() === text)!

async function choose(shown: VueWrapper, title: string, action: string) {
  await shown.find(`button[aria-label="Actions for ${title}"]`).trigger('click')
  await flushPromises()
  await body
    .findAll('[role=menuitem]')
    .find((item) => item.text() === action)!
    .trigger('click')
  await vi.waitFor(() => expect(dialog().exists()).toBe(true))
  await flushPromises()
}

const closed = () => vi.waitFor(() => expect(dialog().exists()).toBe(false))

beforeEach(() => {
  vi.useFakeTimers({ now: new Date('2026-12-24T12:00:00'), toFake: ['Date'] })
})
afterEach(() => {
  for (const shown of mounted.splice(0)) shown.unmount()
  useChatStore().forget()
  useConversationsStore().forget()
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

describe('the list of conversations', () => {
  const local = (time: string) => new Date(time).toISOString()
  const three = [
    listed('one', { title: 'Weeks', last_message_at: local('2026-12-24T09:00:00') }),
    listed('two', {
      title: 'Report',
      team: 'ops team',
      last_message_at: local('2026-12-23T23:59:00'),
    }),
    listed('three', { title: markup, last_message_at: local('2026-12-01T09:00:00') }),
  ]

  it('has links in the order of the hub without a head of one group', async () => {
    start({ [list]: [page(three)] })
    // In place of the stand-in of the test utils, which marks no link.
    const { RouterLink } = useNuxtApp().vueApp._context.components
    const shown = await showList({
      route: '/t/ops%20team/two',
      global: { components: { RouterLink } },
    })

    expect(shown.find('nav').attributes('aria-label')).toBe('Conversations')
    expect(shown.findAll('h2')).toHaveLength(0)
    const links = shown.findAll('a')
    expect(links.map((link) => link.attributes('href'))).toEqual([
      expect.stringMatching(/\/c\/one$/),
      expect.stringMatching(/\/t\/ops%20team\/two$/),
      expect.stringMatching(/\/c\/three$/),
    ])
    expect(links[1]!.text()).toContain('ops team')
    // Only the open one is marked.
    expect(links.map((link) => link.attributes('aria-current'))).toEqual([
      undefined,
      'page',
      undefined,
    ])
    expect(links[1]!.classes()).toEqual(expect.arrayContaining(['before:w-0.75', 'before:bg-lead']))
    expect(shown.findAll('li')[1]!.classes()).toContain('has-aria-[current=page]:bg-selected')
    // A title is text, never HTML.
    expect(links[2]!.get('span.font-medium').text()).toBe(markup)
    expect(links[2]!.attributes('title')).toBe(markup)
    expect(shown.find('img, b').exists()).toBe(false)
  })

  it('links only to the conversations of the selected team while another reading is pending', async () => {
    const old = listed('work', { team: 'ops', title: 'Operations work' })
    const current = listed('work', { team: 'design', title: 'Design work' })
    const delayed = Promise.withResolvers<Response>()
    const hub = start({
      [list]: [page([old]), () => delayed.promise, page([current])],
    })
    const conversations = useConversationsStore()

    await conversations.load('ops')
    const shown = await mountSuspended(ConversationList, { props: { team: 'ops' } })
    expect(shown.get('a').text()).toContain(old.title)
    expect(shown.get('a').attributes('href')).toMatch(/\/teams\/ops\/conversations\/c\/work$/)

    const earlier = conversations.refresh('ops')
    await vi.waitFor(() => expect(hub.to('GET', '/api/v1/sessions')).toHaveLength(2))
    const later = conversations.load('design')
    await shown.setProps({ team: 'design' })
    expect(shown.text()).not.toContain(old.title)
    await later
    await flushPromises()
    expect(shown.get('a').text()).toContain(current.title)
    expect(shown.get('a').attributes('href')).toMatch(/\/teams\/design\/conversations\/c\/work$/)

    delayed.resolve(page([old])())
    await earlier
    await flushPromises()
    expect(shown.text()).not.toContain(old.title)
    expect(shown.get('a').text()).toContain(current.title)
    expect(hub.to('GET', '/api/v1/sessions').map((request) => request.query)).toEqual([
      { team: 'ops' },
      { team: 'ops' },
      { team: 'design' },
    ])
  })

  it('says that it is being read, and that there is nothing', async () => {
    let answer = (_: Response) => {}
    start({ [list]: [() => new Promise((resolve) => (answer = resolve))] })
    const reading = useConversationsStore().load()
    const shown = await show(ConversationList)
    expect(shown.text()).toBe('Loading…')
    answer(page([])())
    await reading
    await flushPromises()

    expect(shown.text()).toBe('Your conversations will be here.')
  })

  it('keeps what it has when it cannot be read, and tries again', async () => {
    start({
      [list]: [refused('try_again', 503), page([three[0]!]), noAnswer, page([three[0]!])],
    })
    const shown = await showList()
    expect(shown.text()).toContain('The hub cannot do this right now.')
    expect(shown.text()).not.toContain('Loading…')
    await buttonIn(shown, 'Try again').trigger('click')
    await flushPromises()
    expect(shown.findAll('a')).toHaveLength(1)
    expect(buttonIn(shown, 'Try again')).toBeUndefined()

    await useConversationsStore().load()
    await flushPromises()
    expect(shown.text()).toContain('No answer from the hub')
    expect(shown.findAll('a')).toHaveLength(1)
  })

  it('shows older ones and moves the focus to them', async () => {
    const hub = start({ [list]: [page([three[0]!], 'next'), page([three[1]!, three[2]!])] })
    const shown = await showList()
    const button = buttonIn(shown, 'Show older')
    button.element.focus()
    await button.trigger('click')
    await flushPromises()

    expect(hub.to('GET', '/api/v1/sessions')[1]?.query).toEqual({ cursor: 'next' })
    expect(shown.findAll('a')).toHaveLength(3)
    expect(buttonIn(shown, 'Show older')).toBeUndefined()
    expect(document.activeElement).toBe(shown.findAll('a')[1]!.element)
  })

  it('renames one in a dialog that stays until the hub agrees', async () => {
    const title = 'PUT /api/v1/sessions/one/title'
    const hub = start({
      [list]: [page([three[0]!]), page([three[0]!]), page([three[0]!]), noAnswer],
      [title]: [refused('invalid_title', 422), noAnswer, json({ title: 'Months' })],
    })
    const shown = await showList()
    await choose(shown, 'Weeks', 'Rename')
    const field = dialog().find('input')
    expect(field.element.value).toBe('Weeks')
    await vi.waitFor(() => expect(document.activeElement).toBe(field.element))
    expect([field.element.selectionStart, field.element.selectionEnd]).toEqual([0, 5])

    await field.setValue('')
    await dialog().find('form').trigger('submit')
    await flushPromises()
    expect(dialog().text()).toContain('Use one line of 1 to 200 characters.')
    expect(dialog().find('input').attributes('aria-invalid')).toBe('true')
    await field.setValue('Months ')
    await dialog().find('form').trigger('submit')
    await flushPromises()
    expect(dialog().text()).toContain('No answer from the hub')
    expect(dialog().find('input').element.value).toBe('Months ')
    expect(shown.find('a span.font-medium').text()).toBe('Weeks')
    await dialog().find('form').trigger('submit')
    await closed()

    expect(shown.find('a span.font-medium').text()).toBe('Months')
    expect(hub.to('PUT', '/api/v1/sessions/one/title').map(({ body }) => body)).toEqual([
      { title: '' },
      { title: 'Months ' },
      { title: 'Months ' },
    ])
    await vi.waitFor(() =>
      expect(document.activeElement?.getAttribute('aria-label')).toBe('Actions for Months'),
    )
  })

  it('removes one only after a yes, and the focus goes to the next one', async () => {
    const hub = start({
      [list]: [page(three), page(three), page(three.slice(1))],
      'DELETE /api/v1/sessions/one': [
        refused('try_again', 503),
        () => new Response(null, { status: 204 }),
      ],
    })
    const shown = await showList()
    await choose(shown, 'Weeks', 'Remove from list')
    expect(dialog().text()).toContain('Remove from the list?')
    expect(dialog().text()).toContain(
      'The conversation is not deleted: it still opens by its address, and a new message brings it back.',
    )
    await buttonIn(dialog(), 'Cancel').trigger('click')
    await closed()
    expect(hub.to('DELETE', '/api/v1/sessions/one')).toHaveLength(0)

    await choose(shown, 'Weeks', 'Remove from list')
    await buttonIn(dialog(), 'Remove').trigger('click')
    // A browser takes the focus from a disabled button; the DOM of the test does not.
    expect(buttonIn(dialog(), 'Remove').attributes('disabled')).toBeDefined()
    ;(document.activeElement as HTMLElement).blur()
    await flushPromises()
    expect(dialog().find('[role=alert]').text()).toContain('The hub cannot do this right now.')
    expect(shown.findAll('a')).toHaveLength(3)
    expect(document.activeElement).toBe(buttonIn(dialog(), 'Remove').element)
    await buttonIn(dialog(), 'Remove').trigger('click')
    await closed()

    expect(shown.findAll('a')).toHaveLength(2)
    await vi.waitFor(() => expect(document.activeElement).toBe(shown.find('a').element))
  })

  it.each([
    ['refusal', refused('try_again', 503)],
    ['yes', json({ title: 'Months' })],
  ])('keeps a late %s out of the dialog of another one', async (_, late) => {
    const waiting: ((response: Response) => void)[] = []
    const answer = () => new Promise<Response>((resolve) => waiting.push(resolve))
    start({
      [list]: [page(three)],
      'PUT /api/v1/sessions/one/title': [answer],
      'DELETE /api/v1/sessions/one': [answer],
    })
    const shown = await showList()
    for (const [action, button] of [
      ['Rename', 'Save'],
      ['Remove from list', 'Remove'],
    ] as const) {
      await choose(shown, 'Weeks', action)
      if (action === 'Rename') await dialog().find('form').trigger('submit')
      else await buttonIn(dialog(), button).trigger('click')
      await vi.waitFor(() => expect(waiting).toHaveLength(1))
      await buttonIn(dialog(), 'Cancel').trigger('click')
      await closed()
      await choose(shown, 'Report', action)
      const before = dialog().text()
      waiting.pop()!(late())
      await flushPromises()

      expect(dialog().attributes('data-state')).toBe('open')
      expect(dialog().text()).toBe(before)
      expect(buttonIn(dialog(), button).attributes('disabled')).toBeUndefined()
      await buttonIn(dialog(), 'Cancel').trigger('click')
      await closed()
      // The list has it again for the second dialog.
      await useConversationsStore().load()
    }
  })
})

describe('the menu', () => {
  it('takes an open dialog away with its person', async () => {
    start({ [list]: [page([listed('one', { title: 'Secret of Ada' })])] })
    await useConversationsStore().load()
    const shown = await show(SideMenu)
    await choose(shown, 'Secret of Ada', 'Rename')
    expect(dialog().find('input').element.value).toBe('Secret of Ada')
    // As the session does when somebody else has signed in.
    useConversationsStore().forget()
    useSessionStore().person = { id: 'bob', name: 'Bob' }
    await flushPromises()

    await closed()
    expect(document.body.innerHTML).not.toContain('Secret of Ada')
  })

  it('has the list once in every place and no id twice', async () => {
    const hub = start({ [list]: [page([listed('one'), listed('two')])] })
    const Twice = defineComponent(() => () => [h(DefaultLayout), h(SideMenu)])
    const shown = await show(Twice)

    expect(shown.findAll('nav[aria-label=Conversations]')).toHaveLength(3)
    expect(shown.findAll('nav[aria-label=Conversations] a')).toHaveLength(6)
    expect(hub.to('GET', '/api/v1/sessions')).toHaveLength(1)
    const ids = shown.findAll('[id]').map((one) => one.attributes('id'))
    expect(ids).not.toHaveLength(0)
    expect(new Set(ids).size).toBe(ids.length)
  })

  it('reads the list again when the tab is seen again or somebody else is here', async () => {
    const hub = start({ [list]: [page([listed('one')])] })
    await show(DefaultLayout)
    const reads = () => hub.to('GET', '/api/v1/sessions').length
    const seen = vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden')
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    expect(reads()).toBe(1)
    seen.mockReturnValue('visible')
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    expect(reads()).toBe(2)
    seen.mockRestore()
    useSessionStore().person = { id: 'bob', name: 'Bob' }
    await flushPromises()
    expect(reads()).toBe(3)

    mounted.pop()!.unmount()
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    expect(reads()).toBe(3)
  })
})

describe('the header of a conversation', () => {
  it('has the title of the list, and a new one at once', async () => {
    start({
      [list]: [
        page([listed('one', { title: 'Weeks' })]),
        page([listed('one', { title: 'Months' })]),
      ],
      'GET /api/v1/agents': [
        json({
          model: 'm-1',
          models: ['m-1'],
          teams: [],
          profile: 'guided',
          mattermost: false,
          company_sign_in: false,
          autonomy: 'full',
        }),
      ],
      'GET /api/v1/sessions/one': [json(conversation(done('Hello')))],
      'PUT /api/v1/sessions/one/title': [json({ title: 'Months' })],
    })
    const conversations = useConversationsStore()
    const address = { team: null, name: 'one' }
    const shown = await show(ConversationView, { props: { address } })
    expect(shown.find('h1').text()).toBe('Message 1')
    await conversations.load()
    await flushPromises()
    expect(shown.find('h1').text()).toBe('Weeks')
    const renaming = conversations.rename(conversations.entries![0]!, 'Months')
    await renaming
    await nextTick()

    expect(shown.find('h1').text()).toBe('Months')
    await vi.waitFor(() => expect(document.title).toBe('Months · Kumonren'))
  })
})
