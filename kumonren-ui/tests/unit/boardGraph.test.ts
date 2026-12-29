import { expect, it } from 'vitest'
import { boardGraph, reachable } from '../../app/utils/boardGraph'

const cards = [
  { id: 'release', status: 'todo', waits_for: ['design', 'review'] },
  { id: 'review', status: 'todo', waits_for: ['code', 'docs'] },
  { id: 'design', status: 'done', waits_for: [] },
  { id: 'docs', status: 'ready', waits_for: ['design'] },
  { id: 'other', status: 'todo', waits_for: ['hidden'] },
  { id: 'code', status: 'running', waits_for: ['design'] },
  { id: 'dropped', status: 'cancelled', waits_for: ['code'] },
] as const

it('uses the longest path, preserving board order within each parallel step and all direct links', () => {
  const graph = boardGraph(cards)
  expect(graph.columns.map((step) => step.map((card) => card.id))).toEqual([
    ['design', 'other'],
    ['docs', 'code'],
    ['review', 'dropped'],
    ['release'],
  ])
  expect(graph.parents.get('release')).toEqual(['design', 'review'])
  expect(graph.blockers).toEqual(
    new Map([
      ['docs', 1],
      ['code', 1],
      ['review', 1],
    ]),
  )
  expect(reachable(graph.children, 'code')).toEqual(new Set(['review', 'release', 'dropped']))
  expect(reachable(graph.parents, 'review')).toEqual(new Set(['code', 'docs', 'design']))
})

it('limits both directions to a completion card and its recursive prerequisites', () => {
  const graph = boardGraph(cards, 'review')
  expect(graph.columns.map((step) => step.map((card) => card.id))).toEqual([
    ['design'],
    ['docs', 'code'],
    ['review'],
  ])
  expect(graph.children.get('design')).toEqual(['docs', 'code'])
  expect(graph.blockers.has('review')).toBe(false)
  expect(boardGraph(cards, 'other').columns).toEqual([[cards[4]]])
})
