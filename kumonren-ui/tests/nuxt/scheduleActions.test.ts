import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, onTestFinished, vi } from 'vitest'
import SchedulesPage from '~/pages/schedules.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { type Asked, hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const report = {
  id: 't1',
  name: 'Report',
  prompt: 'Sum up the night',
  team: null,
  conversation: null,
  next_at: '2027-01-04T05:00:00Z',
  paused: false,
  script: null,
  cron: '0 9 * * 1-5',
  zone: 'Europe/Samara',
  can_run_now: true,
}

type Answer = (asked: Asked) => Response | Promise<Response>

async function open(triggers: object[], routes: Record<string, Answer[]>) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    'GET /api/v1/triggers': [json({ works_while_away: true, triggers })],
    'GET /api/v1/agents': [json({ teams: [], models: ['m-1'], model: 'm-1' })],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  async function mountPage() {
    const page = await mountSuspended(SchedulesPage)
    await vi.waitFor(() => expect(page.text()).toContain('Report'))
    await flushPromises()
    return page
  }
  let page = await mountPage()
  onTestFinished(() => page.unmount())
  return {
    page,
    changes: () => standIn.asked.filter(({ method }) => method !== 'GET'),
    async reopen() {
      page.unmount()
      page = await mountPage()
      return page
    },
  }
}

async function press(page: VueWrapper, label: string) {
  await page.get(`button[aria-label="${label}"]`).trigger('click')
  await flushPromises()
}

afterEach(() => {
  useConversationsStore().forget()
  useChatStore().agents = null
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
  window.sessionStorage.clear()
})

it('offers Run now only where the hub allows it and opens the elapsed schedule history', async () => {
  const { page, changes } = await open(
    [
      report,
      {
        ...report,
        id: 't2',
        name: 'Alarms',
        next_at: null,
        cron: undefined,
        zone: undefined,
        event: { check: 'token', header: 'x-token', path: '/hooks/t2' },
        can_run_now: false,
      },
      { ...report, id: 't3', name: 'Past', cron: undefined, zone: undefined, next_at: null },
      { ...report, id: 't4', name: 'Paused', paused: true, can_run_now: false },
      { ...report, id: 't5', name: 'Loop', can_run_now: false },
      { ...report, id: 't6', name: 'Legacy', can_run_now: undefined },
    ],
    {
      'POST /api/v1/triggers/t3/runs': [json({ id: 'manual-1' }, 202)],
      'GET /api/v1/triggers/t3/runs': [
        json({ runs: [{ id: 'manual-1', planned_at: '2027-01-01T05:00:00Z', state: 'due' }] }),
      ],
    },
  )
  const actions = page.findAll('button[aria-label^="Run "][aria-label$=" now"]')
  expect(actions.map((button) => button.attributes('aria-label'))).toEqual([
    'Run Report now',
    'Run Past now',
  ])
  await press(page, 'Run Past now')
  expect(changes()[0]).toMatchObject({
    method: 'POST',
    path: '/api/v1/triggers/t3/runs',
    body: null,
    query: {},
  })
  expect(changes()[0]!.headers.get('x-form-key')).toBe('key-1')
  expect(page.get('button[aria-label="Starts of Past"]').attributes('aria-expanded')).toBe('true')
  expect(page.get('ul[aria-label="Past starts of Past"]').text()).toContain('Waits to be sent.')
})

it('keeps one Run now key while the outcome is unknown and makes a new one after an answer', async () => {
  const pending = Promise.withResolvers<Response>()
  const { page, changes } = await open([report], {
    'POST /api/v1/triggers/t1/runs': [
      () => pending.promise,
      refused('unavailable', 503),
      json({ id: 'manual-1' }, 202),
      json({ id: 'manual-2' }, 202),
    ],
    'GET /api/v1/triggers/t1/runs': [json({ runs: [] })],
  })
  await press(page, 'Run Report now')
  expect(page.get('button[aria-label="Run Report now"]').attributes('disabled')).toBeDefined()
  await press(page, 'Run Report now')
  expect(changes()).toHaveLength(1)

  pending.reject(new TypeError('network'))
  await flushPromises()
  expect(page.get('[role="alert"]').text()).toContain('It is not known if it got this')
  await press(page, 'Run Report now')
  await press(page, 'Run Report now')
  await press(page, 'Run Report now')

  const keys = changes().map((request) => request.headers.get('idempotency-key'))
  const uuid = /^[\da-f]{8}-[\da-f]{4}-4[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/i
  expect(keys).toEqual([expect.stringMatching(uuid), keys[0], keys[0], expect.stringMatching(uuid)])
  expect(keys[3]).not.toBe(keys[0])
})

it.each(['available', 'blocked'])(
  'replays an accepted run after leaving and reopening Schedules with tab storage %s',
  async (storage) => {
    if (storage === 'blocked') {
      vi.spyOn(window, 'sessionStorage', 'get').mockImplementation(() => {
        throw new DOMException('Storage is blocked', 'SecurityError')
      })
    }
    const accepted = new Map<string | null, string>()
    const { page, changes, reopen } = await open([report], {
      'POST /api/v1/triggers/t1/runs': [
        ({ headers }) => {
          const key = headers.get('idempotency-key')
          const previous = accepted.get(key)
          if (previous) return json({ id: previous }, 202)()
          const id = `manual-${accepted.size + 1}`
          accepted.set(key, id)
          return accepted.size === 1 ? noAnswer() : json({ id }, 202)()
        },
      ],
      'GET /api/v1/triggers/t1/runs': [json({ runs: [] })],
    })
    await press(page, 'Run Report now')
    expect(page.get('[role="alert"]').text()).toContain('It is not known if it got this')
    const reopened = await reopen()
    await press(reopened, 'Run Report now')

    const keys = changes().map(({ headers }) => headers.get('idempotency-key'))
    expect(keys).toEqual([expect.any(String), keys[0]])
    expect([...accepted.values()]).toEqual(['manual-1'])
  },
)

it('keeps a newer unresolved key when an older Run now response arrives late', async () => {
  const late = Promise.withResolvers<Response>()
  const accepted = json({ id: 'manual-1' }, 202)
  const { page, changes, reopen } = await open([report], {
    'POST /api/v1/triggers/t1/runs': [
      () => late.promise,
      accepted,
      noAnswer,
      json({ id: 'manual-2' }, 202),
    ],
    'GET /api/v1/triggers/t1/runs': [json({ runs: [] })],
  })
  await press(page, 'Run Report now')
  const reopened = await reopen()
  await press(reopened, 'Run Report now')
  await press(reopened, 'Run Report now')
  late.resolve(accepted())
  await flushPromises()
  await press(reopened, 'Run Report now')

  const keys = changes().map(({ headers }) => headers.get('idempotency-key'))
  expect(keys).toEqual([expect.any(String), keys[0], expect.any(String), keys[2]])
  expect(keys[2]).not.toBe(keys[0])
})

it('offers Stop run after reload and follows the exact manual run from stopping to stopped', async () => {
  const at = '2027-01-01T05:00:00Z'
  const scheduled = { planned_at: at, state: 'sent', conversation: 'scheduled' }
  const target = { ...scheduled, conversation: 'manual', id: 'run-9' }
  const other = { ...scheduled, conversation: 'other', id: 'run-8' }
  const { page, changes } = await open([report], {
    'GET /api/v1/triggers/t1/runs': [
      json({
        runs: [
          scheduled,
          { ...other, turn_state: 'running', can_stop: true },
          { ...target, turn_state: 'running', can_stop: true },
        ],
      }),
      json({ runs: [{ ...target, turn_state: 'stopping', can_stop: false }] }),
      json({ runs: [{ ...target, turn_state: 'stopped', can_stop: false }] }),
    ],
    'POST /api/v1/triggers/t1/runs/run-9/stop': [json({ state: 'stopping' })],
  })
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    await press(page, 'Starts of Report')
    const history = page.get('ul[aria-label="Past starts of Report"]')
    const stop = 'button[aria-label="Stop run"]'
    expect(history.findAll(stop)).toHaveLength(2)
    const row = history.findAll('li').find((line) => line.find('a[href$="/c/manual"]').exists())!
    await row.get(stop).trigger('click')
    await flushPromises()
    expect(changes()).toMatchObject([
      { method: 'POST', path: '/api/v1/triggers/t1/runs/run-9/stop', body: null, query: {} },
    ])
    expect(history.text()).toContain('Stopping…')
    expect(history.find(stop).exists()).toBe(false)
    await vi.advanceTimersByTimeAsync(2000)
    await flushPromises()
    expect(history.text()).toContain('Stopped.')
  } finally {
    vi.useRealTimers()
  }
})
