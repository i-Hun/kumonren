import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import SkillPage from '~/pages/skills/[name]/index.vue'
import { useSessionStore } from '~/stores/session'
import { at } from '../curatorStandIn'
import { hubStandIn, json, refused } from '../hubStandIn'

// The hub lists a skill once for its age and once for its exclusion.
const states = (excluded: boolean, mayEdit = true) =>
  json({
    skills: [
      { name: 'invoices', stale: true, excluded: false },
      ...(excluded ? [{ name: 'invoices', stale: false, excluded: true }] : []),
    ],
    may_edit: mayEdit,
  })

async function open(
  routes: Parameters<typeof hubStandIn>[0],
  route = '/skills/invoices?scope=team%2Fops',
) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'p1' }, form_key: 'key' })],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'GET /api/v1/skills/invoices': [
      json({ version: 1, description: 'Reconciles.', files: [], sha256: 'a' }),
    ],
    'GET /api/v1/skills/invoices/history': [refused('forbidden', 403)],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(SkillPage, { route })
  await flushPromises()
  const exclusion = () => page.find('[role="switch"]')
  return { page, standIn, exclusion }
}

afterEach(() => vi.unstubAllGlobals())

describe('the curator on the page of a skill', () => {
  it('marks a stale skill and excludes it', async () => {
    const { page, standIn, exclusion } = await open({
      [`GET ${at}/skills`]: [states(false), states(true)],
      [`PUT ${at}/skills/invoices/excluded`]: [() => new Response(null, { status: 204 })],
    })

    await vi.waitFor(() => expect(page.text()).toContain('Stale'))
    expect(page.text()).toContain('Exclude from curator')
    expect(exclusion().attributes('aria-checked')).toBe('false')
    await exclusion().trigger('click')
    await flushPromises()

    const [sent] = standIn.to('PUT', `${at}/skills/invoices/excluded`)
    expect(sent!.query).toEqual({ scope: 'team/ops' })
    expect(sent!.body).toEqual({ excluded: true })
    await vi.waitFor(() => expect(exclusion().attributes('aria-checked')).toBe('true'))
    expect(page.text()).toContain('Stale')
  })

  it('cannot be changed without the right', async () => {
    const { exclusion } = await open({ [`GET ${at}/skills`]: [states(true, false)] })

    await vi.waitFor(() => expect(exclusion().exists()).toBe(true))
    expect(exclusion().attributes('aria-checked')).toBe('true')
    expect(exclusion().attributes('disabled')).toBeDefined()
  })

  it('shows nothing to who is refused', async () => {
    const { page, standIn, exclusion } = await open({
      [`GET ${at}/skills`]: [refused('forbidden', 403)],
    })

    await vi.waitFor(() => expect(standIn.to('GET', `${at}/skills`)).toHaveLength(1))
    await flushPromises()
    expect(exclusion().exists()).toBe(false)
    expect(page.text()).not.toContain('curator')
    expect(page.find('[role="alert"]').exists()).toBe(false)
  })

  it('is not asked about an agent', async () => {
    const { page, standIn, exclusion } = await open({}, '/agents/invoices?scope=team%2Fweb')

    await vi.waitFor(() => expect(page.text()).toContain('Reconciles.'))
    expect(standIn.to('GET', `${at}/skills`)).toHaveLength(0)
    expect(exclusion().exists()).toBe(false)
  })
})
