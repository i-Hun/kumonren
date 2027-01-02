import { join } from 'node:path'
import { expect, it } from 'vitest'
import { readApi } from '../../site/content/api'

it('lists for programs only what the hub promises them', () => {
  const groups = readApi(join(import.meta.dirname, '../../..'))
  expect(groups.map(({ name }) => name)).toEqual(['keys', 'sessions', 'teams', 'turns'])
  const all = groups.flatMap(({ operations }) => operations)
  const has = (method: string, path: string) =>
    all.some((one) => one.method === method && one.path === path)
  expect(has('POST', '/api/v1/sessions/{name}/messages')).toBe(true)
  expect(has('GET', '/api/v1/turns/{turn_id}/steps')).toBe(true)
  // The web UI alone uses these.
  expect(has('DELETE', '/api/v1/sessions/{name}')).toBe(false)
  expect(has('GET', '/api/v1/board')).toBe(false)
})
