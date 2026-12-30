import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { NuxtPage } from '#components'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

async function hub(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'operator', name: 'Operator' }, form_key: 'key' })],
    'GET /api/v1/agents': [
      json({ teams: ['ops', 'design'], models: ['m1'], model: 'm1', autonomy: 'full' }),
    ],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return standIn
}

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

describe('team screens', () => {
  it('keeps unsent words in the team whose agent will receive them', async () => {
    const standIn = await hub({
      'GET /api/v1/written-agents': [json({ agents: [] })],
    })
    const ops = await mountSuspended(NuxtPage, { route: '/teams/ops/conversations/new' })
    try {
      await ops.get('textarea').setValue('Operations draft')
    } finally {
      ops.unmount()
    }
    const design = await mountSuspended(NuxtPage, { route: '/teams/design/conversations/new' })
    try {
      expect(design.get('textarea').element.value).toBe('')
      expect(design.find('[aria-label="Agent"]').exists()).toBe(false)
      expect(standIn.to('GET', '/api/v1/written-agents').map((request) => request.query)).toEqual([
        { team: 'ops' },
        { team: 'design' },
      ])
    } finally {
      design.unmount()
    }
  })

  it('shows the two team inventories without mixing the registries or entry kinds', async () => {
    const card = (team: string, agent: boolean) => ({
      scope: `team/${team}`,
      name: `${team}-${agent ? 'agent' : 'skill'}`,
      description: `${team} reference`,
      version: 2,
      sha256: 'a',
      agent,
    })
    const standIn = await hub({
      'GET /api/v1/skills': [
        ({ query }) =>
          json({
            in_use: query.team ? [card(query.team, false), card(query.team, true)] : [],
            written: [],
          })(),
      ],
      'GET /api/v1/agent-templates': [json({ templates: [] })],
      'GET /api/v1/written-agents': [json({ agents: [] })],
    })
    const shown = await mountSuspended(NuxtPage, { route: '/teams/ops/skills' })
    try {
      await vi.waitFor(() => expect(shown.text()).toContain('ops-skill'))
      expect(shown.text()).not.toContain('ops-agent')
      expect(shown.get('a[href$="/teams/ops/skills/ops-skill"]').text()).toBe('ops-skill')
      await useNuxtApp().$router.push('/teams/design/agents')
      await vi.waitFor(() => expect(shown.text()).toContain('design-agent'))
      expect(shown.text()).not.toContain('design-skill')
      expect(shown.get('a[href$="/teams/design/agents/design-agent"]').text()).toBe('design-agent')
      expect(standIn.to('GET', '/api/v1/written-agents')).toHaveLength(0)
    } finally {
      shown.unmount()
    }
  })

  it('passes the wiki URL team on detail reads and links back to that team', async () => {
    const path = '/api/v1/wiki/pages/page-1'
    const standIn = await hub({
      [`GET ${path}`]: [
        ({ query }) =>
          query.team === 'design'
            ? json({
                id: 'page-1',
                team: 'design',
                kind: 'project',
                confirmed_at: '2026-12-24T09:00:00Z',
                history: [{ title: 'Design handbook', statements: [], version: 1 }],
              })()
            : refused('unknown_page', 404)(),
      ],
    })
    const shown = await mountSuspended(NuxtPage, { route: '/teams/design/wiki/page-1?team=ops' })
    try {
      await vi.waitFor(() => expect(shown.get('h1').text()).toBe('Design handbook'))
      expect(standIn.to('GET', path)[0]?.query).toEqual({ team: 'design' })
      expect(shown.get('a[href$="/teams/design/wiki"]').text()).toBe('All pages')
    } finally {
      shown.unmount()
    }
  })

  it('requests schedules for the URL team and locks new schedules to that team', async () => {
    const standIn = await hub({
      'GET /api/v1/triggers': [json({ triggers: [], works_while_away: true })],
    })
    const shown = await mountSuspended(NuxtPage, { route: '/teams/ops/schedules' })
    try {
      await vi.waitFor(() =>
        expect(standIn.to('GET', '/api/v1/triggers')[0]?.query).toEqual({ team: 'ops' }),
      )
      expect(shown.find('[aria-label="Agent"]').exists()).toBe(false)
    } finally {
      shown.unmount()
    }
  })

  it('opens a team report without fetching the person’s limits or spend', async () => {
    const standIn = await hub({
      'GET /api/v1/spend': [json({ teams: ['ops'], warnings: [] })],
      'GET /api/v1/limits': [json({ limits: [], may_change: false })],
      'GET /api/v1/spend/report': [json({ rows: [] })],
    })
    const shown = await mountSuspended(NuxtPage, { route: '/teams/ops/spend' })
    try {
      await vi.waitFor(() =>
        expect(standIn.to('GET', '/api/v1/spend/report')[0]?.query).toEqual({
          scope: 'team/ops',
          by: 'person',
        }),
      )
      expect(standIn.to('GET', '/api/v1/limits')).toHaveLength(0)
      expect(standIn.to('GET', '/api/v1/spend')).toHaveLength(0)
    } finally {
      shown.unmount()
    }
  })
})
