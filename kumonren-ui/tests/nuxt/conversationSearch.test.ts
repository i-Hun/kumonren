import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import AnswerText from '~/components/AnswerText.vue'
import ConversationList from '~/components/ConversationList.vue'
import ConversationView from '~/components/ConversationView.vue'
import SideMenu from '~/components/SideMenu.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import {
  conversation,
  done,
  hubStandIn,
  json,
  listed,
  openStream,
  page,
  refused,
  turn,
} from '../hubStandIn'

const match = {
  team: 'ops team',
  name: 'two',
  turn_id: 'first',
  source: 'reply',
  snippet: '<img src=x onerror="alert(1)"><b>bold</b>',
  link: '/app/t/ops%20team/two#turn-first',
}

let shown: VueWrapper

function start(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn(routes)
  vi.stubGlobal('fetch', hub.fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  return hub
}

afterEach(() => {
  shown.unmount()
  useNuxtApp().$i18n.locale.value = 'en'
  useChatStore().forget()
  useConversationsStore().forget()
  vi.unstubAllGlobals()
})

async function search(query: string) {
  await shown.get('input[aria-label="Search conversations"]').setValue(query)
  await shown.get('form').trigger('submit')
  await flushPromises()
}

it('searches beyond the list, without putting words in a URL, and links to matching turns', async () => {
  const matches = [
    match,
    {
      team: null,
      name: 'old #1',
      turn_id: 'second',
      source: 'question',
      snippet: 'Where is my report?',
      link: '/app/c/old%20%231#turn-second',
    },
  ]
  const hub = start({
    'GET /api/v1/sessions': [page([listed('two', { title: 'Report', team: 'ops team' })], 'next')],
    'POST /api/v1/session-search': [json({ matches })],
  })
  await useConversationsStore().load()
  shown = await mountSuspended(ConversationList, { attachTo: document.body })
  await search('  50%_off  ')

  const [sent] = hub.to('POST', '/api/v1/session-search')
  expect(sent?.body).toEqual({ query: '50%_off' })
  expect(sent?.query).toEqual({})
  expect(sent?.headers.get('x-form-key')).toBe('key-1')
  const links = shown.findAll('a')
  expect(links.map((link) => link.attributes('href'))).toEqual(matches.map(({ link }) => link))
  expect(links[0]!.text()).toContain('Report')
  expect(links[0]!.text()).toContain('Team ops team')
  expect(links[0]!.text()).toContain('Reply')
  expect(links[0]!.text()).toContain(match.snippet)
  expect(links[0]!.find('img, b').exists()).toBe(false)
  expect(links[1]!.text()).toContain('Question')
  expect(links[1]!.text()).toContain('Where is my report?')
  expect(shown.text()).not.toContain('Show older')

  await shown.get('button[aria-label="Clear search"]').trigger('click')
  expect(shown.text()).toContain('Show older')
  expect(shown.text()).not.toContain('Where is my report?')
  expect(document.activeElement).toBe(shown.get('input').element)
})

it('explains an invalid search and allows a retry', async () => {
  start({
    'POST /api/v1/session-search': [refused('invalid_query', 422), json({ matches: [match] })],
  })
  shown = await mountSuspended(ConversationList)
  await search('x'.repeat(201))
  expect(shown.get('[role=alert]').text()).toContain('1 to 200 characters')
  await search('bold')
  expect(shown.find('[role=alert]').exists()).toBe(false)
  expect(shown.text()).toContain(match.snippet)
})

it('drops a late reading after the words change, even when the person searches again', async () => {
  const { promise, resolve } = Promise.withResolvers<Response>()
  const hub = start({
    'POST /api/v1/session-search': [() => promise, json({ matches: [] })],
  })
  useConversationsStore().entries = [listed('Recent')]
  shown = await mountSuspended(ConversationList)
  await search('  ')
  expect(hub.asked).toHaveLength(0)
  await search('first')
  expect(shown.text()).toContain('Loading…')
  await search('second')
  expect(shown.text()).toContain('No matching turns.')
  resolve(json({ matches: [match] })())
  await flushPromises()
  expect(shown.text()).toContain('No matching turns.')
  await shown.get('input').setValue('')
  expect(shown.text()).toContain('Recent')
})

it('renames the models link without changing its destination', async () => {
  start({})
  shown = await mountSuspended(SideMenu)
  const link = () => shown.get('a[href="/app/models"]').text()
  expect(link()).toBe('Models')
  useNuxtApp().$i18n.locale.value = 'ru'
  await flushPromises()
  expect(link()).toBe('Модели')
})

it('takes the search and its results away when another person signs in', async () => {
  start({ 'POST /api/v1/session-search': [json({ matches: [match] })] })
  shown = await mountSuspended(SideMenu)
  await search('private')
  expect(shown.text()).toContain(match.snippet)

  useSessionStore().person = { id: 'bob', name: 'Bob' }
  await flushPromises()
  expect(shown.get('input').element.value).toBe('')
  expect(shown.text()).not.toContain(match.snippet)
})

it.each(['/c/one', '/c/one#turn-t1'])(
  'returns focus to the conversation region after approval on %s',
  async (route) => {
    const approval = {
      id: 'a1',
      tool: 'send',
      arguments: '{}',
      action_digest: 'sha256:1',
      expires_at: '2026-12-24T13:30:00Z',
      earlier_outcome_unknown: false,
      waits_for: [],
    }
    start({
      'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'], teams: [] })],
      'GET /api/v1/sessions/one': [
        json(conversation(turn({ state: 'waiting', approval }))),
        json(conversation(done('Sent'))),
      ],
      'GET /api/v1/turns/t1/events': [openStream().answer],
      'POST /api/v1/sessions/one/turns/t1/approvals/a1': [json({})],
    })
    shown = await mountSuspended(ConversationView, {
      attachTo: document.body,
      route,
      props: { address: { name: 'one', team: null } },
    })
    const initial = route.includes('#') ? '#turn-t1' : 'textarea'
    await vi.waitFor(() => expect(document.activeElement).toBe(shown.get(initial).element))
    const approve = shown.findAll('button').find((button) => button.text() === 'Approve')!
    approve.element.focus()
    await approve.trigger('click')
    await flushPromises()
    expect(shown.text()).toContain('Sent')
    expect(document.activeElement).toBe(shown.get('[role="region"][tabindex="0"]').element)
  },
)

it('opens a linked turn after loading and follows a new link in the same conversation', async () => {
  const { promise, resolve } = Promise.withResolvers<Response>()
  const hub = start({
    'GET /api/v1/teams/ops%20team/sessions/two': [() => promise],
    'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'], teams: ['ops team'] })],
  })
  shown = await mountSuspended(ConversationView, {
    attachTo: document.body,
    route: '/t/ops%20team/two#turn-first',
    props: { address: { name: match.name, team: match.team } },
  })
  expect(shown.text()).toContain('Loading…')
  const read = conversation(
    done('First reply', { turn_id: 'first' }),
    null,
    done('Second reply', { turn_id: 'second' }),
    done('Last reply', { turn_id: 'last' }),
  )
  // The first two turns traded places around a cancelled message.
  read.messages[0]!.sequence = 3
  Object.assign(read.messages[1]!, { waiting: false, cancelled: true, correction_read: null })
  read.messages[2]!.sequence = 1
  resolve(json(read)())
  await flushPromises()
  const first = shown.get('#turn-first')
  expect(first.get('article').attributes('id')).toBe('3')
  expect(first.text()).toContain('Message 1')
  expect(shown.text()).toContain('Cancelled, the agent did not get it.')
  expect(first.text()).toContain('First reply')
  expect(document.activeElement).toBe(first.element)

  await useRouter().push('/t/ops%20team/two#turn-second')
  await flushPromises()
  const second = shown.get('#turn-second')
  expect(document.activeElement).toBe(second.element)
  expect(second.get('article').attributes('id')).toBe('1')
  expect(second.text()).toContain('Second reply')
  expect(hub.to('GET', '/api/v1/teams/ops%20team/sessions/two')).toHaveLength(1)
})

it('places a completed reply after its correction and branches using its owning sequence', async () => {
  const read = conversation(done('Corrected reply'), null, done('Later reply', { turn_id: 't2' }))
  Object.assign(read.messages[0]!, { sequence: 7, answer_at: 2 })
  Object.assign(read.messages[1]!, { waiting: false, correction_read: true })
  const branch = '/api/v1/teams/ops%20team/sessions/two/branch'
  const hub = start({
    'GET /api/v1/teams/ops%20team/sessions/two': [json(read)],
    'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'], teams: ['ops team'] })],
    [`POST ${branch}`]: [refused('branch_unavailable', 409)],
  })
  shown = await mountSuspended(ConversationView, {
    attachTo: document.body,
    props: { address: { name: match.name, team: match.team } },
  })
  await flushPromises()
  const text = shown.text()
  expect(text.indexOf('Corrected reply')).toBeGreaterThan(text.indexOf('Message 2'))
  expect(text.indexOf('Corrected reply')).toBeLessThan(text.indexOf('Message 3'))

  const action = shown
    .findAll('button')
    .find((button) => button.text() === 'Branch from this reply')!
  await action.trigger('click')
  await flushPromises()
  const dialog = document.querySelector('[role="dialog"]')
  Array.from(dialog?.querySelectorAll('button') ?? [])
    .find((button) => button.textContent?.trim() === 'Create branch')!
    .click()
  await flushPromises()
  const [sent] = hub.to('POST', branch)
  expect(sent?.body).toEqual({ from: 'assistant', sequence: 7 })
  expect(sent?.headers.get('x-form-key')).toBe('key-1')
  expect(dialog?.textContent).toContain('Branching is not available')
})

it.each([
  {
    kind: 'an original attachment-only message',
    row: { text: '[attached file 0123456789abcdef0123456789abcdef: report.txt, 10 bytes]' },
    visible: 'report.txt',
  },
  {
    kind: 'a copied attachment-only message with a reply',
    row: {
      text: '',
      copied_attachment: true,
      copied_answer: JSON.stringify({ text: 'Copied reply' }),
    },
    visible: 'A message containing only attachments was here; no files were copied.',
  },
])('branches from $kind using its own sequence', async ({ row, visible }) => {
  const read = conversation(null)
  Object.assign(read.messages[0]!, { sequence: 12, waiting: false, ...row })
  const session = '/api/v1/teams/ops%20team/sessions/two'
  const branch = `${session}/branch`
  const hub = start({
    [`GET ${session}`]: [json(read)],
    'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'], teams: ['ops team'] })],
    [`POST ${branch}`]: [refused('branch_unavailable', 409)],
  })
  shown = await mountSuspended(ConversationView, {
    attachTo: document.body,
    props: { address: { name: match.name, team: match.team } },
  })
  await flushPromises()

  const message = shown.get('article[id="12"]')
  expect(message.text()).toContain(visible)
  if ('copied_attachment' in row) {
    expect(shown.text()).toContain('Copied reply')
    expect(message.find('a').exists()).toBe(false)
  }
  const action = message
    .findAll('button')
    .find((button) => button.text() === 'Branch from this message')
  expect(action).toBeDefined()
  await action!.trigger('click')
  await flushPromises()
  const dialog = document.querySelector('[role="dialog"]')
  Array.from(dialog?.querySelectorAll('button') ?? [])
    .find((button) => button.textContent?.trim() === 'Create branch')!
    .click()
  await flushPromises()
  expect(hub.to('POST', branch)[0]?.body).toEqual({ from: 'user', sequence: 12 })
})

it('renders attachment-like text in copied history literally, with no file link', async () => {
  const literal =
    'Quote this literally:\n[attached file 0123456789abcdef0123456789abcdef: literal.txt, 10 bytes]'
  const real = '[attached file fedcba9876543210fedcba9876543210: upload.txt, 20 bytes]'
  const read = conversation(null, null)
  Object.assign(read.messages[0]!, { text: `${literal}\n\n${real}`, waiting: false })
  Object.assign(read.messages[1]!, { text: literal, copied_answer: null, waiting: false })
  start({
    'GET /api/v1/teams/ops%20team/sessions/two': [json(read)],
    'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'], teams: ['ops team'] })],
  })
  shown = await mountSuspended(ConversationView, {
    attachTo: document.body,
    props: { address: { name: match.name, team: match.team } },
  })
  await flushPromises()

  const live = shown.get('article[id="1"]')
  expect(live.text()).toContain(literal)
  expect(live.findAll('a').map((link) => link.attributes('download'))).toEqual(['upload.txt'])

  const copied = shown.get('article[id="2"]')
  expect(copied.text()).toContain(literal)
  expect(copied.find('a').exists()).toBe(false)
})

it('turns only complete local turn addresses in the final answer into links', async () => {
  const personal = '/app/c/one_2#turn-9a'
  const team = '/app/t/team-A/work#turn-abc_23'
  const text = [
    `See **${personal}**. Also (${team})`,
    `<b>other text</b> https://example.test${personal} /app/c/one ${team}/more`,
    `//other${team} ${personal}?x=1 ${team}%2fmore javascript:${personal}`,
  ].join('\n')
  const { RouterLink } = useNuxtApp().vueApp._context.components
  shown = await mountSuspended(AnswerText, {
    props: { answer: JSON.stringify({ text }) },
    global: { components: { RouterLink: RouterLink! } },
  })
  expect(shown.get('strong a').text()).toBe(personal)
  expect(shown.findAll('br')).toHaveLength(2)
  expect(shown.find('b').exists()).toBe(false)
  expect(shown.text()).toContain('<b>other text</b>')
  const links = shown.findAll('a')
  expect(links.map((link) => link.attributes('href'))).toEqual([
    personal,
    team,
    `https://example.test${personal}`,
  ])
  const router = useRouter()
  await links[1]!.trigger('click')
  await vi.waitFor(() =>
    expect(router.currentRoute.value.fullPath).toBe('/t/team-A/work#turn-abc_23'),
  )
})
