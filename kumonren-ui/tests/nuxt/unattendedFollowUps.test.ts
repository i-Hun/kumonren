import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import ChatNotSent from '~/components/ChatNotSent.vue'
import ConversationView from '~/components/ConversationView.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { conversation, done, hubStandIn, json, listed, refused } from '../hubStandIn'

let shown: VueWrapper | undefined

afterEach(() => {
  shown?.unmount()
  shown = undefined
  useChatStore().forget()
  useConversationsStore().forget()
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

const skill = '---\nname: invoices\ndescription: "Reads."\n---\nRead the table.\n'
const offered = done('Ready.', {
  steps: [
    {
      kind: 'tool_call',
      name: 'skills',
      arguments: '{}',
      outcome: 'returned',
      result: 'Shown.',
      suggestion: { name: 'invoices', description: 'Reads.', skill_md: skill },
    },
  ],
})

const history = json({
  versions: [{ version: 1, state: 'draft', sha256: 'abc' }],
  in_use: null,
  moves: 0,
  resource_id: '1',
  archive_revision: 0,
  may_publish: true,
  agent_changes: [],
})
const version = json({
  version: 1,
  sha256: 'abc',
  files: [{ path: 'SKILL.md', text: skill }],
  findings: [],
})

const followUps = [
  '/api/v1/autonomy',
  '/api/v1/sessions/one/autonomy',
  '/api/v1/machines',
  '/api/v1/sessions/one/machine',
  '/api/v1/written-agents',
  '/api/v1/skills/invoices/history',
  '/api/v1/skills/invoices/versions/1',
]

function stand(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn({
    'GET /api/v1/agents': [json({ models: ['m-1'], model: 'm-1', teams: [], chat: null })],
    'GET /api/v1/model-purposes': [
      json({ can_edit: false, models: [], purposes: [], operations: [] }),
    ],
    'GET /api/v1/autonomy': [
      json({ mode: 'full', changes: 0, hasModeResetOverrides: false, aspects: [], tools: [] }),
    ],
    'GET /api/v1/sessions/one/autonomy': [json({ mode: null, choices: ['limited', 'full'] })],
    'GET /api/v1/machines': [json({ machines: [{ id: 'm1', name: 'Laptop', seen_at: null }] })],
    'GET /api/v1/sessions/one/machine': [json({ id: 'm1' })],
    'GET /api/v1/written-agents': [json({ agents: [] })],
    'GET /api/v1/skills/invoices/history': [history],
    'GET /api/v1/skills/invoices/versions/1': [version],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  const marks = (path: string) =>
    hub.to('GET', path).map(({ headers }) => headers.get('x-unattended'))
  return { hub, marks }
}

/** The list has news of the open conversation, as after work elsewhere. */
async function news() {
  useConversationsStore().$patch((state) => {
    state.entries = [listed('one', { unread: true })]
  })
  await flushPromises()
}

async function open(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = stand(routes)
  shown = await mountSuspended(ConversationView, {
    props: { address: { team: null, name: 'one' } },
  })
  await flushPromises()
  return standIn
}

describe('what follows from a reading that the page made by itself', () => {
  it('does not keep the session either', async () => {
    const { marks } = await open({
      'GET /api/v1/sessions/one': [json(conversation()), json(conversation(offered))],
    })
    for (const path of followUps) expect(marks(path), path).toEqual([])

    await news()

    for (const path of followUps) {
      await vi.waitFor(() => expect(marks(path).length, path).toBeGreaterThan(0))
      expect(new Set(marks(path)), path).toEqual(new Set(['1']))
    }
  })

  it('keeps it when the person opened the conversation or presses to read again', async () => {
    const { marks } = await open({
      'GET /api/v1/sessions/one': [json(conversation(offered))],
      'GET /api/v1/machines': [
        refused('try_again', 503),
        json({ machines: [{ id: 'm1', name: 'Laptop', seen_at: null }] }),
      ],
    })
    for (const path of followUps.filter((path) => !path.endsWith('/machine'))) {
      await vi.waitFor(() => expect(marks(path).length, path).toBeGreaterThan(0))
      expect(new Set(marks(path)), path).toEqual(new Set([null]))
    }
    // The last reading was by itself; the press is the person's.
    useChatStore().visit!.unattended = true
    await shown!
      .findAll('button')
      .find((one) => one.text().includes('Machines not read'))!
      .trigger('click')
    await flushPromises()
    expect(marks('/api/v1/machines')).toEqual([null, null])
    expect(marks('/api/v1/sessions/one/machine')).toEqual([null])
  })

  it('includes the poll for what the bot could not send', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] })
    const { marks } = stand({
      'GET /api/v1/agents': [json({ models: ['m-1'], model: 'm-1', teams: [], chat: 'WhatsApp' })],
      'GET /api/v1/mattermost': [json({ not_sent: null })],
    })
    shown = await mountSuspended(ChatNotSent)
    await flushPromises()
    const before = marks('/api/v1/mattermost')
    expect(before).toEqual([null])

    await vi.advanceTimersByTimeAsync(30_000)
    await flushPromises()

    expect(marks('/api/v1/mattermost')).toEqual([null, '1'])
  })
})
