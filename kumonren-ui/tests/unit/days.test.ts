import { afterEach, describe, expect, it, vi } from 'vitest'
import { byDay } from '../../app/utils/days'
import { listed } from '../hubStandIn'

const at = (...times: string[]) => times.map((time) => listed(time, { last_message_at: time }))
const days = (now: string, ...times: string[]) =>
  byDay(at(...times), new Date(now)).map(({ day, entries }) => [day, entries.length])

describe('the days of the list', () => {
  afterEach(() => vi.unstubAllEnvs())

  it('begin at midnight', () => {
    vi.stubEnv('TZ', 'UTC')
    const times = ['2026-12-24T00:00:00Z', '2026-12-23T23:59:59Z', '2026-12-22T23:59:59Z']
    expect(days('2026-12-24T00:00:01Z', ...times)).toEqual([
      ['Today', 1],
      ['Yesterday', 1],
      ['Earlier', 1],
    ])
  })

  it('are those of the time zone of the browser', () => {
    const [now, evening] = ['2026-12-24T08:00:00Z', '2026-12-23T20:00:00Z']
    vi.stubEnv('TZ', 'UTC')
    expect(days(now, evening)).toEqual([['Yesterday', 1]])
    vi.stubEnv('TZ', 'Asia/Novosibirsk')
    expect(days(now, evening)).toEqual([['Today', 1]])
  })

  it('know a yesterday of 23 hours', () => {
    vi.stubEnv('TZ', 'Europe/Berlin')
    // The clocks went forward on 29 March, so it began 23 hours before the 30th.
    const times = ['2026-03-28T23:00:00Z', '2026-03-28T22:30:00Z']
    expect(days('2026-03-29T22:30:00Z', ...times)).toEqual([
      ['Yesterday', 1],
      ['Earlier', 1],
    ])
  })

  it('know a day of 25 hours and the new year', () => {
    vi.stubEnv('TZ', 'Europe/Berlin')
    // The clocks went back on 25 October: 24 hours before is still the same day.
    expect(days('2026-10-25T22:30:00Z', '2026-10-24T22:30:00Z')).toEqual([['Today', 1]])
    expect(days('2027-01-01T10:00:00Z', '2026-12-31T10:00:00Z')).toEqual([['Yesterday', 1]])
  })

  it('keep the order, have no empty ones, and take a clock that is behind', () => {
    vi.stubEnv('TZ', 'UTC')
    const times = ['2026-12-25T01:00:00Z', '2026-12-24T09:00:00Z', '2026-12-01T09:00:00Z']
    const groups = byDay(at(...times), new Date('2026-12-24T23:59:00Z'))
    expect(groups.map(({ day }) => day)).toEqual(['Today', 'Earlier'])
    expect(groups[0]?.entries.map(({ name }) => name)).toEqual(times.slice(0, 2))
    expect(byDay([], new Date())).toEqual([])
  })
})
