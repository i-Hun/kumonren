import { describe, expect, it } from 'vitest'
import { draftOf, emptyDraft, localInput, planRequest, unixSeconds } from '../../app/utils/plan'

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
    const request = (budget: string) => planRequest({ ...goal, budget })
    expect(request('0.000001')).toMatchObject({ plan: { budget_micro: 1 } })
    expect(request('0,000001')).toMatchObject({ plan: { budget_micro: 1 } })
    expect(request(' 12 ')).toMatchObject({ plan: { budget_micro: 12_000_000 } })
    expect(request('0.0000001')).toEqual({ field: 'budget_micro' })
    expect(request('-1')).toEqual({ field: 'budget_micro' })
  })

  it.each([2_000_001, Number.MAX_SAFE_INTEGER])(
    'keeps %d microdollars through editing a plan',
    (budget) => {
      const plan = {
        mode: 'goal' as const,
        criterion: 'Tests pass',
        check_command: 'make test',
        max_cycles: 7,
        budget_micro: budget,
        deadline: new Date(2027, 0, 2, 10, 30, 15).getTime() / 1000,
        start_at: null,
        start_note: null,
      }
      const { start_at: _at, start_note: _note, ...sent } = plan
      expect(planRequest(draftOf(plan))).toEqual({ plan: sent })
    },
  )

  it('shows a time as the input of a local time takes it', () => {
    const at = new Date(2027, 0, 2, 3, 4).getTime() / 1000
    expect(localInput(at)).toBe('2027-01-02T03:04')
    expect(unixSeconds(localInput(at))).toBe(at)
  })
})
