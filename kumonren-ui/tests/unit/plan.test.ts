import { describe, expect, it } from 'vitest'
import {
  draftOf,
  emptyDraft,
  localInput,
  microDollars,
  planRequest,
  unixSeconds,
} from '../../app/utils/plan'

const goal = { ...emptyDraft(), mode: 'goal' as const, criterion: 'Tests pass' }

describe('the plan of a card', () => {
  it('is classic by default and names no field of a goal', () => {
    expect(planRequest({ ...emptyDraft(), criterion: 'left over' })).toEqual({
      plan: { mode: 'classic' },
    })
  })

  it('is a goal with a cycle limit of 20 and no other limit by default', () => {
    expect(planRequest(goal)).toEqual({
      plan: {
        mode: 'goal',
        criterion: 'Tests pass',
        check_command: null,
        max_cycles: 20,
        budget_micro: null,
        deadline: null,
      },
    })
  })

  it('sends money as microdollars and a local time as unix seconds', () => {
    const draft = {
      ...goal,
      command: 'make test',
      cycles: '5',
      budget: '1.5',
      deadline: '2027-01-02T10:30',
    }
    expect(planRequest(draft)).toMatchObject({
      plan: {
        check_command: 'make test',
        max_cycles: 5,
        budget_micro: 1_500_000,
        deadline: new Date(2027, 0, 2, 10, 30).getTime() / 1000,
      },
    })
  })

  it('names the field that is no number, and does not drop it', () => {
    expect(planRequest({ ...goal, cycles: '2.5' })).toEqual({ field: 'max_cycles' })
    expect(planRequest({ ...goal, budget: 'ten' })).toEqual({ field: 'budget_micro' })
    expect(planRequest({ ...goal, deadline: 'soon' })).toEqual({ field: 'deadline' })
  })

  it('reads money exactly', () => {
    expect(microDollars('0.000001')).toBe(1)
    expect(microDollars(' 12 ')).toBe(12_000_000)
    expect(microDollars('0.0000001')).toBeNull()
    expect(microDollars('-1')).toBeNull()
  })

  it('keeps every value when a plan is shown in the form and sent again', () => {
    const plan = {
      mode: 'goal' as const,
      criterion: 'Tests pass',
      check_command: 'make test',
      max_cycles: 7,
      budget_micro: 2_000_001,
      deadline: new Date(2027, 0, 2, 10, 30, 15).getTime() / 1000,
      start_at: null,
      start_note: null,
    }
    const { start_at: _at, start_note: _note, ...sent } = plan
    expect(planRequest(draftOf(plan))).toEqual({ plan: sent })
  })

  it('shows a time as the input of a local time takes it', () => {
    const at = new Date(2027, 0, 2, 3, 4).getTime() / 1000
    expect(localInput(at)).toBe('2027-01-02T03:04')
    expect(unixSeconds(localInput(at))).toBe(at)
  })
})
