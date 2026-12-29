import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, expect, it, vi } from 'vitest'
import ConversationView from '~/components/ConversationView.vue'
import WrittenAgentChoice from '~/components/WrittenAgentChoice.vue'
import SkillPage from '~/pages/skills/[name]/index.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { conversation, done, hubStandIn, json, openStream, refused, turn } from '../hubStandIn'

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

it('shows who changed an agent and lets a publisher retire it', async () => {
  const history = {
    versions: [
      {
        version: 1,
        state: 'published',
        sha256: 'a',
        author: 'p2',
        changed_by: 'p2',
        changed_at: '2026-12-01T10:00:00Z',
      },
    ],
    in_use: 1,
    moves: 1,
    resource_id: '1',
    archive_revision: 0,
    may_publish: true,
    people: [{ id: 'p2', name: 'Olga' }],
    releases: [{ move: 1, version: 1, moved_by: 'p2', moved_at: '2026-12-01T10:01:00Z' }],
    retired: false,
    retirements: [{ revision: 2, retired: false, actor: 'p2', changed_at: '2026-12-02T10:00:00Z' }],
  }
  const { to, fetch } = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'p1' }, form_key: 'key-1' })],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'GET /api/v1/skills/on-call': [refused('unknown_skill', 404)],
    'GET /api/v1/skills/on-call/history': [
      json({ ...history, agent_changes: [] }),
      // The refreshed response can come from a hub that has not been upgraded.
      json({ ...history, retired: true }),
    ],
    'GET /api/v1/skills/on-call/access': [json({ changes: [], people: [] })],
    'PUT /api/v1/skills/on-call/retired': [json({ replayed: false })],
  })
  vi.stubGlobal('fetch', fetch)
  await useSessionStore().load()

  const page = await mountSuspended(SkillPage, { route: '/agents/on-call?scope=team%2Fops' })

  await vi.waitFor(() => expect(page.text()).toContain('Olga put version 1 in use'))
  expect(page.text()).toContain('Olga brought the agent back')
  const retire = page.findAll('button').find((button) => button.text() === 'Retire')
  await retire!.trigger('click')

  await vi.waitFor(() => expect(page.text()).toContain('This agent takes no new turn.'))
  const [sent] = to('PUT', '/api/v1/skills/on-call/retired')
  expect(sent!.body).toEqual({ retired: true, revision: 2 })
})

const retired = {
  agent: 'team/ops/on-call',
  name: 'on-call',
  scope: 'team/ops',
  description: 'Looks into an alert.',
  may_invoke: false,
  may_edit: false,
  retired: true,
}

it.each([
  ['a running turn still takes corrections', turn(), false],
  ['a new turn is not sent', done('Ready'), true],
])('for a retired agent %s', async (_, last, blocked) => {
  const { fetch } = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'p1' }, form_key: 'key-1' })],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'GET /api/v1/agents': [
      json({
        model: 'm-1',
        models: ['m-1'],
        profile: 'guided',
        teams: [],
        mattermost: false,
        company_sign_in: false,
        autonomy: 'full',
      }),
    ],
    'GET /api/v1/written-agents': [json({ agents: [retired] })],
    'GET /api/v1/sessions/one': [json({ ...conversation(last), agent: retired.agent })],
    'GET /api/v1/turns/t1/events': [openStream().answer],
  })
  vi.stubGlobal('fetch', fetch)
  await useSessionStore().load()

  const page = await mountSuspended(ConversationView, {
    props: { address: { team: null, name: 'one' } },
  })

  await vi.waitFor(() => {
    const choice = page.findComponent(WrittenAgentChoice)
    expect(choice.vm.available).toBe(true)
    expect(choice.vm.blocked).toBe(blocked)
  })
  page.unmount()
})
