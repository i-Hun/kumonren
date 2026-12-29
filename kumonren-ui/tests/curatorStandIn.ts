import { json } from './hubStandIn'

export const effective = {
  curation: true,
  merging: true,
  rebuild: false,
  limit_bytes: 20000,
  target_bytes: 12000,
  every_hours: 24,
  stale_days: 30,
  archive_days: 90,
  model: '',
}
export const unset = Object.fromEntries(Object.keys(effective).map((key) => [key, null]))

export const settings = (fields: Record<string, unknown> = {}) =>
  json({ own: unset, effective, switched_off: [], models: ['m-1'], may_edit: true, ...fields })

export const run = (fields: Record<string, unknown> = {}) => ({
  id: 'r1',
  scope: 'personal/p1',
  kind: 'merge',
  skills: ['invoices'],
  state: 'done',
  report: {
    moved: ['notes/old.md'],
    merged: [{ old: 'bills', new: 'invoices' }],
    removed: [{ line: 'Call the old server.', reason: 'Gone.', evidence: 'It answered 404.' }],
    unchecked: ['reports'],
    stale: ['letters'],
    error: 'One skill was too long.',
  },
  changes: [],
  model: 'm-1',
  started_at: '2026-12-24T08:00:00Z',
  ...fields,
})

export const at = '/api/v1/skill-curator'

/** The routes of a curator page where p1 may change the own scope. */
export const curator = (mayEdit = true) => ({
  'GET /api/v1/me': [json({ person: { id: 'p1', name: 'p1' }, form_key: 'key' })],
  'GET /api/v1/sign-in': [json({ kind: 'token' })],
  [`GET ${at}/scopes`]: [
    json({
      scopes: [
        { scope: 'personal/p1', may_edit: mayEdit },
        { scope: 'team/ops', may_edit: false },
        { scope: 'installation', may_edit: mayEdit },
      ],
    }),
  ],
  [`GET ${at}/settings`]: [settings({ may_edit: mayEdit })],
  [`GET ${at}/runs`]: [json({ runs: [run()] })],
  [`GET ${at}/archive`]: [
    json({ skills: [{ name: 'letters', archived_at: '2026-12-20T08:00:00Z' }] }),
  ],
})
