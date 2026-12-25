import { describe, expect, it } from 'vitest'
import { actionsFor, retryKeys, type Action, markName } from '../../app/utils/board'

const me = 'p1'

function allowed(status: string, assignee: string | null, run: string | null = null) {
  return actionsFor({ status, assignee, waits_for: [] }, me, run).sort()
}

const sorted = (...actions: Action[]) => actions.sort()

describe('the actions of a task', () => {
  it('changes what has not started', () => {
    expect(allowed('todo', null)).toEqual(sorted('assign', 'link', 'cancel'))
    expect(allowed('ready', null)).toEqual(sorted('assign', 'link', 'cancel'))
  })

  it('starts a ready task of mine or of the agent, and nobody else', () => {
    expect(allowed('ready', me)).toContain('start')
    expect(allowed('ready', 'agent')).toContain('start')
    expect(allowed('ready', 'p2')).not.toContain('start')
    expect(allowed('todo', me)).not.toContain('start')
  })

  it('offers to stop waiting only where the task waits', () => {
    const task = { status: 'todo', assignee: null, waits_for: ['a'] }
    expect(actionsFor(task, me, null)).toContain('unlink')
    expect(allowed('todo', null)).not.toContain('unlink')
  })

  it('finishes only my own running task', () => {
    expect(allowed('running', me)).toEqual(sorted('finish', 'release', 'cancel'))
    expect(allowed('running', 'p2')).toEqual(sorted('release', 'cancel'))
  })

  it('stops the agent, and releases it only without a working turn', () => {
    for (const run of ['running', 'waiting', 'stopping']) {
      expect(allowed('running', 'agent', run)).toEqual(sorted('stop', 'cancel'))
    }
    for (const run of [null, 'stopped', 'done', 'failed']) {
      expect(allowed('running', 'agent', run)).toEqual(sorted('stop', 'release', 'cancel'))
    }
  })

  it('answers a review and a block', () => {
    expect(allowed('review', 'agent')).toEqual(sorted('accept', 'send_back', 'cancel'))
    expect(allowed('blocked', me)).toEqual(sorted('unblock', 'cancel'))
  })

  it('does nothing with a closed task', () => {
    expect(allowed('done', me)).toEqual([])
    expect(allowed('cancelled', me)).toEqual([])
  })
})

describe('idempotency keys', () => {
  const press = { action: 'accept', revision: 1 }

  it('keeps the key of a press until the hub has answered it', () => {
    const keys = retryKeys()
    const first = keys.of(press)
    expect(first).toMatch(/^[A-Za-z0-9_-]{1,64}$/)
    // Nothing came back, or the hub failed: the change may be there.
    for (const status of [0, 503, 500, 401, 403]) {
      keys.answered(press, status)
      expect(keys.of(press)).toBe(first)
    }
  })

  it('gives another press another key', () => {
    const keys = retryKeys()
    const first = keys.of(press)
    expect(keys.of({ ...press, revision: 2 })).not.toBe(first)
    for (const status of [200, 409, 422]) {
      const before = keys.of(press)
      keys.answered(press, status)
      expect(keys.of(press)).not.toBe(before)
    }
  })
})

describe('the name behind the mark of an assignee', () => {
  const me = { id: 'ada', name: 'Ada Lovelace' }
  it.each([
    [null, ''],
    ['agent', 'Team ops'],
    ['ada', 'Ada Lovelace'],
    ['bob', 'bob'],
  ])('of %j is %j', (assignee, name) => {
    expect(markName(assignee, 'ops', me)).toBe(name)
  })
})
