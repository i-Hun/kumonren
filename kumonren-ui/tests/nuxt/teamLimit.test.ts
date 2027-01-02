import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import TeamLimit from '~/components/TeamLimit.vue'
import { useSessionStore } from '~/stores/session'
import { ended, hubStandIn, json } from '../hubStandIn'

let shown: VueWrapper | undefined

afterEach(() => {
  shown?.unmount()
  vi.unstubAllGlobals()
})

async function open(
  may_edit: boolean,
  limits = { installation: 'reversible', team: 'read' as string | null, effective: 'read' },
) {
  const team = { ...limits, may_edit, asks_critical: true }
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    'GET /api/v1/teams/ops/autonomy': [json(team), json({ ...team, asks_critical: false })],
    'PUT /api/v1/teams/ops/autonomy/critical': [ended],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  shown = await mountSuspended(TeamLimit, { props: { team: 'ops' } })
  await flushPromises()
  await vi.waitFor(() => expect(shown?.text()).toContain('Your company:'))
  return shown
}

it('lets a lead choose the limit of the team', async () => {
  const page = await open(true)
  expect(page.find('[aria-label="Agent limit"]').exists()).toBe(true)
  expect(page.text()).toContain('Your company: Ask before what cannot be undone')
})

it('shows Critical as inherited, not as a choice for the team', async () => {
  const page = await open(true, { installation: 'critical', team: null, effective: 'critical' })
  expect(page.text()).toContain('Your company: Ask before critical actions')
  expect(page.text()).toContain('What holds: Ask before critical actions')
  const select = page.getComponent({ name: 'USelect' })
  expect(select.props('items').map(({ value }: { value: string }) => value)).toEqual([
    'none',
    'reversible',
    'read',
  ])
})

it('shows the limit to a member who cannot change it', async () => {
  const page = await open(false)
  expect(page.find('[aria-label="Agent limit"]').exists()).toBe(false)
  expect(page.text()).toContain('Agent limit:Ask before every change')
})

it('lets a lead turn off the question before a critical action', async () => {
  const page = await open(true)
  const ask = page.find('[role="switch"]')
  expect(ask.attributes('aria-checked')).toBe('true')
  await ask.trigger('click')
  await flushPromises()
  await vi.waitFor(() => expect(ask.attributes('aria-checked')).toBe('false'))
})

it('does not let a member turn it off', async () => {
  const page = await open(false)
  expect(page.find('[role="switch"]').attributes('disabled')).toBeDefined()
})
