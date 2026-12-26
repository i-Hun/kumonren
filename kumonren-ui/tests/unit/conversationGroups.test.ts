import { describe, expect, it } from 'vitest'
import { grouped, mergedFirstPage, stepParts, rowTime } from '../../app/utils/conversationGroups'
import { listed } from '../hubStandIn'

const at = (name: string, hour: number, fields = {}) =>
  listed(name, { last_message_at: `2026-12-24T0${hour}:00:00Z`, ...fields })
const shown = (entries: ReturnType<typeof at>[], active: ReturnType<typeof at>[] = []) =>
  grouped(entries, active).map(({ header, entries }) => [header, entries.map(({ name }) => name)])

describe('the groups of the list', () => {
  it('have no head when nothing waits or works', () => {
    expect(shown([at('a', 2), at('b', 1, { state: 'failed' })])).toEqual([[null, ['a', 'b']]])
    expect(shown([])).toEqual([])
  })

  it('take those that wait and work from anywhere, newest first and once', () => {
    const [old, run] = [at('old', 1, { state: 'waiting' }), at('run', 3, { state: 'working' })]
    expect(shown([at('a', 4), run], [run, old])).toEqual([
      ['Waiting for you', ['old']],
      ['Working now', ['run']],
      ['Everything else', ['a']],
    ])
    expect(shown([run])).toEqual([['Working now', ['run']]])
  })

  it('believe the active entry, and keep two agents apart', () => {
    const personal = at('a', 2)
    const team = at('a', 1, { team: 'ops' })
    const groups = grouped([personal, team], [{ ...personal, state: 'working' }])
    expect(groups.map(({ header, entries }) => [header, entries.map((one) => one.team)])).toEqual([
      ['Working now', [null]],
      ['Everything else', ['ops']],
    ])
  })
})

describe('the step of a row', () => {
  it('is said in plain words', () => {
    const words = (kind: string, tool: string | null = null, text: string | null = null) => {
      const [before, code, after] = stepParts({ kind, tool, text } as never)
      return `${before}${code ?? ''}${after}`
    }
    expect(words('approval', 'bash')).toBe('Allow bash?')
    expect(words('question', null, 'Which month?')).toBe('Which month?')
    expect(words('tool', 'bash')).toBe('Running bash')
    expect(words('model')).toBe('Thinking')
    expect(words('paused')).toBe('Paused')
    expect(words('stopping')).toBe('Stopping')
  })
})

describe('a refresh of the first page', () => {
  it('replaces all when there is no more', () => {
    const merged = mergedFirstPage([at('a', 2), at('b', 1)], [at('c', 3)], null)
    expect(merged.map(({ name }) => name)).toEqual(['c'])
  })

  it('keeps the older pages and drops what left the first', () => {
    const old = [at('gone', 8), at('c', 7), at('b', 6), at('a', 5)]
    const merged = mergedFirstPage(old, [at('a', 9), at('c', 7)], 'more')
    expect(merged.map(({ name }) => name)).toEqual(['a', 'c', 'b'])
  })
})

describe('the time of a row', () => {
  it('is the hour today and the date before', () => {
    const now = new Date(2026, 11, 24, 12, 0)
    expect(rowTime(new Date(2026, 11, 24, 9, 5).toISOString(), now)).toBe('09:05')
    expect(rowTime(new Date(2026, 11, 23, 23, 59).toISOString(), now)).toBe('23 Dec')
    expect(rowTime(new Date(2025, 0, 2).toISOString(), now)).toBe('2 Jan 2025')
  })
})
