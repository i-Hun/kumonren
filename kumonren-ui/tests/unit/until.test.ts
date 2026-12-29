import { describe, expect, it } from 'vitest'
import { until } from '../../app/utils/turnState'

describe('the end of a wait', () => {
  const now = new Date('2026-12-25T10:00:00')
  const written = (time: string, options: Intl.DateTimeFormatOptions) =>
    new Date(time).toLocaleString(undefined, options)

  it('is a time of day when it is today', () => {
    const time = '2026-12-25T15:05:00'
    expect(until(time, now)).toBe(written(time, { timeStyle: 'short' }))
  })

  it('has its date when it is another day', () => {
    const time = '2026-12-26T15:05:00'
    expect(until(time, now)).toBe(written(time, { dateStyle: 'medium', timeStyle: 'short' }))
  })
})
