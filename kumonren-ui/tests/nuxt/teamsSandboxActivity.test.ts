import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import TeamsPage from '~/pages/teams/index.vue'
import { ended, hubStandIn, json, refused } from '../hubStandIn'

const company = '/api/v1/sandbox-hosts'
const ops = '/api/v1/teams/ops/sandbox-hosts'
const runtime = { launcher: true, images: 3, sizes: 2 }

afterEach(() => vi.unstubAllGlobals())

async function open(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = hubStandIn({
    'GET /api/v1/teams': [json({ teams: ['ops'], may_create: true })],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  const page = await mountSuspended(TeamsPage)
  await vi.waitFor(() => expect(page.text()).toContain('Network denied'))
  return { page, standIn }
}

async function click(page: VueWrapper, text: string) {
  const button = page.findAll('button').find((one) => one.text() === text)!
  await button.trigger('click')
  await flushPromises()
}

describe('sandbox activity on the Teams page', () => {
  const at = '2026-12-24T08:00:00Z'
  const denial = { id: 7, at, code: 'network_denied', host: 'mirror.example', operation: null }
  const events = [
    { id: 9, at, code: 'admitted', operation: 'start', host: null, command: 'secret' },
    { ...denial, id: 8, host: null, reason: 'https://secret' },
    denial,
  ]
  const log = (hosts: string[] | null, may_change = true) =>
    json({ hosts, may_change, runtime: { ...runtime, events } })
  const field = (page: VueWrapper) =>
    page.get('input[aria-label="Hosts, with commas between them"]')

  it('show only safe installation events and configuration, not team attribution', async () => {
    const { page } = await open({ [`GET ${company}`]: [log([], false)] })
    expect(page.text()).toContain('Launcher configured')
    expect(page.text()).toContain('Images: 3')
    expect(page.text()).toContain('Sizes: 2')
    expect(page.text()).toContain('not one team')
    expect(page.get('time').attributes('datetime')).toBe(at)
    expect(page.text()).toContain('Admitted: start')
    expect(page.text()).toContain('Network denied')
    expect(page.text()).toContain('mirror.example')
    expect(page.text()).not.toContain('secret')
    expect(page.text()).not.toContain('Choose a list')
  })

  const choose = async (page: VueWrapper, value: string) => {
    page.getComponent({ name: 'USelect' }).vm.$emit('update:modelValue', value)
    await flushPromises()
  }

  it.each([
    ['company', company],
    ['team/ops', ops],
  ] as const)('append one reported host only to the chosen list: %s', async (value, path) => {
    const append = Promise.withResolvers<Response>()
    const refresh = Promise.withResolvers<Response>()
    const { page, standIn } = await open({
      [`GET ${company}`]: [log([]), () => refresh.promise],
      [`GET ${ops}`]: [json({ hosts: ['old.org'], may_change: true })],
      [`POST ${path}`]: [() => append.promise],
    })
    expect(page.findAll('button').filter((b) => b.text() === 'Choose a list')).toHaveLength(1)
    const draft = 'draft.example, another.org'
    if (path === ops) await field(page).setValue(draft)
    await click(page, 'Choose a list')
    expect(page.text()).not.toContain('Add host')
    await choose(page, value)
    if (path === ops) expect(page.text()).toContain('old.org')
    await click(page, 'Add host')
    expect(standIn.to('POST', path)[0]!.body).toEqual({ event: denial.id, host: denial.host })
    const input = field(page).element as HTMLInputElement
    expect(input.disabled).toBe(true)
    append.resolve(ended())
    await flushPromises()
    expect(standIn.to('GET', company)).toHaveLength(2)
    expect(input.disabled).toBe(true)
    refresh.resolve(log(path === company ? [denial.host] : [])())
    await flushPromises()
    expect(input.disabled).toBe(false)
    expect(input.value).toBe(path === ops ? draft : denial.host)
    if (path === company) expect(page.text()).toContain('Now: mirror.example')
    else expect(standIn.to('GET', ops)).toHaveLength(2)
  })

  it('requires a clean company draft before adding a denied host to the company', async () => {
    const { page, standIn } = await open({
      [`GET ${company}`]: [log(['old.org']), log(['old.org', denial.host])],
      [`POST ${company}`]: [ended],
    })
    await click(page, 'Choose a list')
    await choose(page, 'company')
    await field(page).setValue('draft.org')
    expect(page.text()).toContain('Save or undo your company list edits')
    expect(page.text()).not.toContain('Add host')
    expect(standIn.to('POST', company)).toHaveLength(0)
    await field(page).setValue('old.org')
    await click(page, 'Add host')
    expect((field(page).element as HTMLInputElement).value).toBe('old.org, mirror.example')
    expect(page.text()).toContain('Already on this list.')
  })

  it('does not turn inheritance into a team override or claim a failed change', async () => {
    const { page, standIn } = await open({
      [`GET ${company}`]: [log(['old.org'])],
      [`GET ${ops}`]: [json({ hosts: null, may_change: true })],
      [`POST ${company}`]: [refused('host_list_conflict', 409)],
    })
    await click(page, 'Choose a list')
    await choose(page, 'team/ops')
    expect(page.text()).toContain('inherits the company list')
    expect(page.text()).not.toContain('Add host')
    await choose(page, 'company')
    await click(page, 'Add host')
    expect(page.text()).toContain('Review the list')
    expect(page.text()).toContain('Now: old.org')
    expect(standIn.to('POST', ops)).toHaveLength(0)
  })
})
