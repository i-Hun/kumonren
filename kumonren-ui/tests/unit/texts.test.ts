import { describe, expect, it } from 'vitest'
import { readAnswer } from '../../app/utils/answer'
import { sizeText, splitMessage } from '../../app/utils/attached'
import { costText, dollars } from '../../app/utils/money'
import { createOutbox } from '../../app/utils/outbox'
import { stepsTitle } from '../../app/utils/turnState'
import type { Turn } from '../../app/types/chat'
import { numbered, turn } from '../hubStandIn'

describe('money', () => {
  it('is exact', () => {
    expect(dollars(0)).toBe('$0.00')
    expect(dollars(240)).toBe('$0.00024')
    expect(dollars(1_500_001)).toBe('$1.500001')
    expect(dollars(Number.MAX_SAFE_INTEGER)).toBe('$9,007,199,254.740991')
    expect(costText({ settled_micro: 2100, held_micro: 0 })).toBe('$0.0021')
    expect(costText({ settled_micro: 2100, held_micro: 3000 })).toBe('$0.0021 + $0.003 held')
  })
})

describe('a message with files', () => {
  const id = 'a'.repeat(32)
  const line = (name: string) => `[attached file ${id}: ${name}, 12 bytes]`
  const file = (name: string) => ({ id, name, bytes: 12 })

  it('is its text and its files', () => {
    expect(splitMessage('Hello')).toEqual({ text: 'Hello', files: [] })
    expect(splitMessage(`Read\n\n${line('a, 1 bytes]')}\n${line('b')}`)).toEqual({
      text: 'Read',
      files: [file('a, 1 bytes]'), file('b')],
    })
    expect(splitMessage(line('a'))).toEqual({ text: '', files: [file('a')] })
    // Only the end is from the hub.
    const quoted = `${line('a')}\nWhat is this?`
    expect(splitMessage(quoted)).toEqual({ text: quoted, files: [] })
  })

  it('tells how large they are', () => {
    expect([999, 1000, 1_500_000].map(sizeText)).toEqual(['999 B', '1 KB', '1.5 MB'])
  })
})

describe('the outbox', () => {
  it('keeps the key of a message until it is confirmed', () => {
    const outbox = createOutbox()
    const key = outbox.keyFor('/c/one', 'Hello')
    expect(outbox.keyFor('/c/one', 'Hello')).toBe(key)
    outbox.drop('/c/one')
    expect(outbox.keyFor('/c/one', 'Hello')).not.toBe(key)
  })

  it('gives another text and another conversation a key of their own', () => {
    const outbox = createOutbox()
    const key = outbox.keyFor('/c/one', 'Hello')
    const other = outbox.keyFor('/c/one', 'Hello!')
    expect(other).not.toBe(key)
    expect(outbox.keyFor('/c/two', 'Hello!')).not.toBe(other)
  })

  it('keeps the key while another conversation gets a message', () => {
    const outbox = createOutbox()
    const key = outbox.keyFor('/c/one', 'Hello')
    outbox.keyFor('/c/two', 'Hi')
    outbox.drop('/c/two')
    expect(outbox.keyFor('/c/one', 'Hello')).toBe(key)
    outbox.clear()
    expect(outbox.keyFor('/c/one', 'Hello')).not.toBe(key)
  })
})

describe('an answer', () => {
  const change = {
    store: 'Samara',
    field: 'orders',
    kind: 'changed',
    citations: [{ report: 'a.json', pointer: '/samara', value: 870 }],
  }
  const total = { name: 'orders', value_a: 870, value_b: 702, value: -168 }

  it('of the personal agent is its text', () => {
    expect(readAnswer('{"text":"<b>Hi</b>"}')).toEqual({ kind: 'text', text: '<b>Hi</b>' })
  })

  it('of the comparison has rows and sources', () => {
    const raw = JSON.stringify({ deltas: [change], aggregates: [total] })
    const source = { report: 'a.json', pointer: '/samara', value: 870 }
    expect(readAnswer(raw)).toEqual({
      kind: 'comparison',
      totals: [{ name: 'orders', before: 870, after: 702, difference: -168 }],
      changes: [{ store: 'Samara', field: 'orders', kind: 'changed', sources: [source] }],
      raw,
    })
  })

  it('of an unknown shape stays whole', () => {
    const broken = { deltas: [change, { ...change, citations: [{}] }], aggregates: [total] }
    for (const raw of ['Answer', '[]', '{"text":"a","more":1}', JSON.stringify(broken)]) {
      expect(readAnswer(raw)).toEqual({ kind: 'other', raw })
    }
  })
})

describe('the title of the steps', () => {
  const steps = numbered(
    { kind: 'model_call', model: 'm', outcome: 'answered', spare: false },
    { kind: 'model_call', model: 'm', outcome: 'not_yet', spare: false },
  )
  it('counts what is over while the agent works', () => {
    const title = (fields: Partial<Turn>, read = steps) => stepsTitle(turn(fields), read, '$0.01')
    expect(title({})).toBe('Working, 1 step done')
    expect(title({ state: 'waiting' })).toBe('2 steps so far, $0.01')
    expect(title({ state: 'stopped' })).toBe('2 steps, $0.01')
  })
  it('knows how many there are before they are read', () => {
    const title = (fields: Partial<Turn>) => stepsTitle(turn(fields), [], '$0.01')
    expect(title({ step_count: 1000 })).toBe('Working, 1,000 steps done')
    expect(title({ step_count: 1000, state: 'stopped' })).toBe('1,000 steps, $0.01')
  })
})
