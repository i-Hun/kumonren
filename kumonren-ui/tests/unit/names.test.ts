import { expect, it } from 'vitest'
import { withNames } from '../../app/utils/audit'
import { agentWords, scopeName } from '../../app/utils/skills'

const ann = { id: 'p1', name: 'Ann' }
const names = new Map([['p2', 'Bob']])

it.each([
  ['company', 'company'],
  ['team/p2', 'team/p2'],
  ['personal/p1', 'Ann'],
  ['personal/p2', 'Bob'],
  ['personal/p3', 'another person'],
])('reads the scope %s as %s', (scope, words) => {
  expect(scopeName(scope, ann, names)).toBe(words)
})

it.each([
  ['personal/p1/notes', 'notes'],
  ['person/p1/notes', 'notes'],
  ['team/ops/on-call', 'team/ops/on-call'],
])('reads the agent %s as %s', (agent, words) => {
  expect(agentWords(agent)).toBe(words)
})

it('names the people in an entry of the action log', () => {
  expect(withNames('session/p2/one', names)).toBe('session/Bob/one')
  expect(withNames('team/ops', names)).toBe('team/ops')
})
