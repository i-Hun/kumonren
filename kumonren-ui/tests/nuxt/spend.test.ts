import { clearNuxtState } from '#imports'
import { flushPromises } from '@vue/test-utils'
import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import SpendPage from '~/pages/spend.vue'
import { useSessionStore } from '~/stores/session'
import { firstDay } from '~/utils/spendSpan'
import { ended, hubStandIn, json } from '../hubStandIn'

const row = {
  key: 'plan',
  label: 'Plan the launch',
  team: null,
  requests: 3,
  settled_micro: 1_500_000,
  held_micro: 0,
  input_tokens: 12_400,
  output_tokens: 900,
}
const none = { limit_micro: null, used_micro: 0 }
const team = {
  kind: 'team',
  id: 'ops',
  name: 'ops',
  limit_micro: 2_000_000,
  used_micro: 1_800_000,
  day: { limit_micro: 500_000, used_micro: 500_000 },
  month: none,
}

const comparison = {
  report: {
    month: '2024-03',
    agent_done: 5,
    accepted: {
      count: 4,
      first_pass_share: 0.75,
      send_backs: 2,
      mean_seconds: 5400,
      mean_cost_micro: 125_000,
    },
    human: null,
  },
  baseline: {
    month: '2023-12',
    agent_done: null,
    accepted: null,
    human: { count: 3, mean_seconds: 7200 },
  },
}

async function open(mayChange: boolean, routes: Parameters<typeof hubStandIn>[0] = {}) {
  clearNuxtState('spend')
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    'GET /api/v1/spend': [
      json({
        company: mayChange,
        teams: ['ops', 'sales'],
        warnings: [
          { limit: 'team', team: 'ops', period: 'all', state: 'near' },
          { limit: 'team', team: 'ops', period: 'day', state: 'reached' },
        ],
      }),
    ],
    'GET /api/v1/spend/report': [json({ rows: [row] })],
    'GET /api/v1/limits': [json({ may_change: mayChange, limits: [team] })],
    'PUT /api/v1/limits/team/ops': [() => new Response(null, { status: 204 })],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(SpendPage)
  onTestFinished(() => page.unmount())
  await vi.waitFor(() => expect(page.text()).toContain('Plan the launch'))
  await flushPromises()
  async function choose(scope: string) {
    page.getComponent({ name: 'USelect' }).vm.$emit('update:modelValue', scope)
    await flushPromises()
  }
  async function compare() {
    await page.get('form[aria-label="Compare task outcomes"]').trigger('submit')
    await flushPromises()
  }
  const report = () => page.get('input[aria-label="Report month"]')
  const baseline = () => page.get('input[aria-label="Pre-adoption baseline"]')
  const table = () => page.find('table[aria-label="Team task outcomes"]')
  return { page, standIn, choose, compare, report, baseline, table }
}

afterEach(() => vi.unstubAllGlobals())

describe('spend', () => {
  it('shows the own spend by conversation and warns of a near limit', async () => {
    const { page, standIn } = await open(false)
    expect(standIn.to('GET', '/api/v1/spend/report')[0]!.query).toEqual({
      scope: 'own',
      by: 'conversation',
    })
    expect(page.text()).toContain('More than 80% of the spending limit of team ops is used.')
    expect(page.text()).toContain('The daily spending limit of team ops is used up')
    expect(page.text()).toContain('until the next day (UTC)')
    expect(page.text()).toContain('Total $1.50')
    expect(page.text()).toContain('12.4k / 900')
    expect(page.text()).toContain('Estimated cost')
    expect(page.text()).toContain('Today $0.50 of $0.50.')
    expect(page.text()).toContain('Used up')
    expect(page.text()).toContain('Only an administrator changes one.')
    expect(page.text()).not.toContain('Change limit')
  })

  it('lets an administrator change and remove a limit', async () => {
    const { page, standIn } = await open(true)
    const click = async (name: string) => {
      await page
        .findAll('button')
        .find((button) => button.text() === name)!
        .trigger(name === 'Save limit' ? 'submit' : 'click')
      await flushPromises()
    }
    await click('Change limit')
    await page.get('input[aria-label="Limit of Team ops in dollars"]').setValue('5.000001')
    await click('Save limit')
    await click('Change limit')
    await click('Remove limit')
    await vi.waitFor(() => expect(standIn.to('PUT', '/api/v1/limits/team/ops')).toHaveLength(2))
    expect(standIn.to('PUT', '/api/v1/limits/team/ops').map((one) => one.body)).toEqual([
      { limit_micro: 5_000_001, period: 'all' },
      { limit_micro: null, period: 'all' },
    ])
  })

  it('keeps a Russian limit draft when switching to English before saving', async () => {
    const { page, standIn } = await open(true, {
      'GET /api/v1/me': [
        json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', language: 'ru' }),
      ],
      'GET /api/v1/limits': [
        json({ may_change: true, limits: [{ ...team, limit_micro: 1_000_000_001 }] }),
      ],
      'PUT /api/v1/me/language': [ended],
    })
    await page.get('button[aria-label="Изменить лимит: Команда ops"]').trigger('click')
    const field = page.get('input[aria-label="Лимит в долларах: Команда ops"]')
    expect((field.element as HTMLInputElement).value).toBe('1000,000001')
    await field.setValue('1.500001')
    const form = page.get('li form')
    const save = form.get('button[type="submit"]')
    expect(save.attributes('disabled')).toBeUndefined()
    await field.setValue('1000000,000001')
    expect(save.attributes('disabled')).toBeDefined()
    await field.setValue('999999,999999')
    await useSessionStore().chooseLanguage('en')
    const edited = page.get('input[aria-label="Limit of Team ops in dollars"]')
    expect((edited.element as HTMLInputElement).value).toBe('999999,999999')
    expect(save.attributes('disabled')).toBeUndefined()
    await form.trigger('submit')
    await flushPromises()
    expect(standIn.to('PUT', '/api/v1/limits/team/ops').map((request) => request.body)).toEqual([
      { limit_micro: 999_999_999_999, period: 'all' },
    ])
  })

  it('compares the selected team’s outcomes without turning private figures into zeros', async () => {
    const { page, standIn, choose, report, baseline, compare, table } = await open(false, {
      'GET /api/v1/spend/outcomes': [json(comparison)],
    })
    expect(page.text()).not.toContain('Report month')
    await choose('team/ops')
    expect(page.text()).toContain('Report month')
    await report().setValue('2024-03')
    await baseline().setValue('2023-12')
    await compare()
    expect(standIn.to('GET', '/api/v1/spend/outcomes').map((one) => one.query)).toEqual([
      { team: 'ops', report: '2024-03', baseline: '2023-12' },
    ])
    expect(
      table()
        .findAll('th[scope="col"]')
        .map((cell) => cell.text()),
    ).toEqual(['Measure', 'Report 2024-03', 'Baseline 2023-12'])
    expect(
      table()
        .findAll('tbody tr')
        .map((row) => [
          row.get('th[scope="row"]').text(),
          ...row.findAll('td').map((cell) => cell.text()),
        ]),
    ).toEqual([
      ['Completed agent tasks', '5', 'Unavailable'],
      ['Accepted agent tasks', '4', 'Unavailable'],
      ['Accepted on first review', '75%', 'Unavailable'],
      ['Sent back for changes', '2', 'Unavailable'],
      ['Mean time to acceptance', '1 h 30 min', 'Unavailable'],
      ['Estimated cost per accepted task', '$0.125', 'Unavailable'],
      ['Completed human tasks', 'Unavailable', '3'],
      ['Mean time to human completion', 'Unavailable', '2 h'],
    ])
    expect(page.text()).toContain('fewer than three people')
    await choose('own')
    expect(table().exists()).toBe(false)
    expect(page.text()).not.toContain('Report month')
  })

  it('distinguishes a withheld cost from no charge without hiding the accepted tasks', async () => {
    const accepted = { ...comparison.report.accepted, first_pass_share: 1, send_backs: 0 }
    const { choose, report, baseline, compare, table } = await open(false, {
      'GET /api/v1/spend/outcomes': [
        json({
          report: { ...comparison.report, accepted: { ...accepted, mean_cost_micro: null } },
          baseline: {
            ...comparison.baseline,
            agent_done: 4,
            accepted: { ...accepted, mean_cost_micro: 0 },
          },
        }),
      ],
    })
    await choose('team/ops')
    await report().setValue('2024-03')
    await baseline().setValue('2023-12')
    await compare()
    const cells = (label: string) =>
      table()
        .findAll('tbody tr')
        .find((row) => row.get('th').text() === label)!
        .findAll('td')
        .map((cell) => cell.text())
    expect(cells('Estimated cost per accepted task')).toEqual(['Unavailable', '$0.00'])
    expect(cells('Accepted agent tasks')).toEqual(['4', '4'])
    expect(cells('Sent back for changes')).toEqual(['0', '0'])
  })

  it('drops old results and late replies even after returning to the same comparison', async () => {
    const slow = Promise.withResolvers<Response>()
    const { choose, report, baseline, compare, table, standIn } = await open(false, {
      'GET /api/v1/spend/outcomes': [
        json(comparison),
        () => slow.promise,
        json({ ...comparison, report: { ...comparison.report, agent_done: 12 } }),
      ],
    })
    await choose('team/ops')
    await report().setValue('2024-03')
    await baseline().setValue('2023-12')
    await compare()
    expect(table().get('td').text()).toBe('5')
    await baseline().setValue('2023-11')
    expect(table().exists()).toBe(false)
    await baseline().setValue('2023-12')
    await compare()
    await report().setValue('2024-04')
    await report().setValue('2024-03')
    await compare()
    expect(standIn.to('GET', '/api/v1/spend/outcomes')).toHaveLength(3)
    expect(table().get('td').text()).toBe('12')
    slow.resolve(json(comparison)())
    await flushPromises()
    expect(table().get('td').text()).toBe('12')
    await choose('team/sales')
    expect(table().exists()).toBe(false)
  })

  it('never shows a delayed team result instead of a refusal for the new team', async () => {
    const slow = Promise.withResolvers<Response>()
    const { page, choose, report, baseline, compare, table, standIn } = await open(false, {
      'GET /api/v1/spend/outcomes': [() => slow.promise, json({ error: 'unknown_team' }, 404)],
    })
    await choose('team/ops')
    await report().setValue('2024-03')
    await baseline().setValue('2023-12')
    await compare()
    await choose('team/sales')
    await compare()
    expect(standIn.to('GET', '/api/v1/spend/outcomes').at(-1)?.query.team).toBe('sales')
    slow.resolve(json(comparison)())
    await flushPromises()
    expect(page.text()).toContain('There is no such team, or it is not for you.')
    expect(table().exists()).toBe(false)
  })

  it('requires two ordered, closed months even without a browser month picker', async () => {
    vi.setSystemTime(new Date('2025-01-01T00:01:00Z'))
    onTestFinished(() => {
      vi.useRealTimers()
    })
    const { choose, report, baseline, compare, standIn, page } = await open(true, {
      'GET /api/v1/spend/outcomes': [json({ error: 'invalid_comparison' }, 422)],
    })
    await choose('team/ops')
    expect(report().attributes('max')).toBe('2024-12')
    // Simulate browsers where month fields are ordinary text inputs.
    report().element.setAttribute('type', 'text')
    baseline().element.setAttribute('type', 'text')
    for (const [month, earlier] of [
      ['', '2024-10'],
      ['2024-12', ''],
      ['2024-12', '2024-12'],
      ['2024-11', '2024-12'],
      ['2025-01', '2024-12'],
      ['2025-02', '2024-12'],
      ['2024-12', '2023-13'],
      ['2024-12', '2023-1'],
    ] as const) {
      await report().setValue(month)
      await baseline().setValue(earlier)
      await compare()
    }
    expect(standIn.to('GET', '/api/v1/spend/outcomes')).toHaveLength(0)
    await report().setValue('2024-12')
    await baseline().setValue('2024-11')
    await compare()
    expect(standIn.to('GET', '/api/v1/spend/outcomes')).toHaveLength(1)
    expect(page.get('[role="alert"]').text()).toContain('Choose two complete months')
  })

  it('starts a span of time on its first day in UTC', () => {
    const now = new Date('2027-03-03T23:30:00Z')
    expect(firstDay('all', now)).toBeUndefined()
    expect(firstDay('today', now)).toBe('2027-03-03')
    expect(firstDay('week', now)).toBe('2027-02-25')
    expect(firstDay('days30', now)).toBe('2027-02-02')
    expect(firstDay('month', now)).toBe('2027-03-01')
  })
})
