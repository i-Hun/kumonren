import { describe, expect, it } from 'vitest'
import { readAnswer } from '../../app/utils/answer'
import { readArguments } from '../../app/utils/callArguments'
import { costText, dollars } from '../../app/utils/money'
import { createOutbox } from '../../app/utils/outbox'
import { stepsTitle } from '../../app/utils/turnState'
import { turn } from '../hubStandIn'

describe('money', () => {
  it('is exact', () => {
    expect(dollars(0)).toBe('$0.00')
    expect(dollars(240)).toBe('$0.00024')
    expect(dollars(1_500_001)).toBe('$1.500001')
    expect(costText({ settled_micro: 2100, held_micro: 0 })).toBe('$0.0021')
    expect(costText({ settled_micro: 2100, held_micro: 3000 })).toBe('$0.0021 + $0.003 held')
  })
})

describe('the outbox', () => {
  it('keeps the key of a message until it is confirmed', () => {
    const outbox = createOutbox()
    const key = outbox.keyFor('/c/one', 'Hello')
    expect(outbox.keyFor('/c/one', 'Hello')).toBe(key)
    outbox.clear()
    expect(outbox.keyFor('/c/one', 'Hello')).not.toBe(key)
  })

  it('gives another text and another conversation a key of their own', () => {
    const outbox = createOutbox()
    const key = outbox.keyFor('/c/one', 'Hello')
    const other = outbox.keyFor('/c/one', 'Hello!')
    expect(other).not.toBe(key)
    expect(outbox.keyFor('/c/two', 'Hello!')).not.toBe(other)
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
      sources: [source],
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

describe('the arguments of a call', () => {
  it('are names and texts', () => {
    expect(readArguments('{"text":"Привет","n":[1]}')).toEqual([
      ['text', 'Привет'],
      ['n', '[\n  1\n]'],
    ])
    for (const other of ['{}', '[]', '"a"', 'null', '{']) expect(readArguments(other)).toBeNull()
  })
})

describe('the title of the steps', () => {
  const steps = [
    { kind: 'model_call' as const, model: 'm', outcome: 'answered' as const },
    { kind: 'model_call' as const, model: 'm', outcome: 'not_yet' as const },
  ]
  it('counts what is over while the agent works', () => {
    expect(stepsTitle(turn({ steps }), '$0.01')).toBe('Working, 1 step done')
    expect(stepsTitle(turn({ steps, state: 'waiting' }), '$0.01')).toBe('2 steps so far, $0.01')
    expect(stepsTitle(turn({ steps, state: 'stopped' }), '$0.01')).toBe('2 steps, $0.01')
  })
})
