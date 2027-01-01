/** Keeping a suggested skill: the usual requests about skills, in their order. */
import { t } from './i18n'
import type { Client } from 'openapi-fetch'
import type { paths } from '~/types/api'

export interface Offered {
  scope: string
  name: string
  /** SKILL.md */
  text: string
  /** Put it to use at once. Without it the review of the scope decides. */
  publish: boolean
}

/** `open`: the person may press. `kept`: there is nothing left to do. */
export type Standing = { ok: true; state: 'open' | 'kept' } | { ok: false; problem: string }

function refused(problem: () => string) {
  return {
    ok: false as const,
    get problem() {
      return problem()
    },
  }
}

const taken = () => t('library.nameTaken')

type Hub = Client<paths>

/** A move from history always names the resource and move that were read together. */
export function useSkillVersion(
  api: Hub,
  { scope, name }: { scope: string; name: string },
  body: { version: number; moves: number; resource_id: string },
) {
  return api.PUT('/api/v1/skills/{name}/in-use', {
    params: { path: { name }, query: { scope } },
    body,
  })
}

interface Found {
  ok: true
  moves: number
  inUse: number | null
  /** Version 1; absent when the hub has nothing of the skill. */
  version?: { state: string; sha256: string; resourceId: string }
}

type Read = Found | { ok: false; problem: string }

async function read(
  api: Hub,
  { scope, name, text }: Offered,
  headers: () => Record<string, string> = () => ({}),
): Promise<Read> {
  const params = { path: { name }, query: { scope } }
  const history = await outcome(
    api.GET('/api/v1/skills/{name}/history', { params, headers: headers() }),
  )
  if (!history.ok && history.status !== 404) return refused(() => problemText(history))
  const known = history.ok ? history.data : null
  if (!known?.versions.length) return { ok: true, moves: 0, inUse: null }
  const [version, ...more] = known.versions
  if (more.length > 0 || version!.version !== 1) return refused(taken)
  const shown = await outcome(
    api.GET('/api/v1/skills/{name}/versions/{version}', {
      params: { path: { name, version: 1 }, query: { scope } },
      headers: headers(),
    }),
  )
  if (!shown.ok) return refused(() => problemText(shown))
  const [file, ...others] = shown.data.files
  if (others.length > 0 || file?.path !== 'SKILL.md' || file.text !== text) {
    return refused(taken)
  }
  return {
    ok: true,
    moves: known.moves,
    inUse: known.in_use,
    version: { state: version!.state, sha256: shown.data.sha256, resourceId: known.resource_id },
  }
}

function done(offered: Offered, found: Found) {
  if (offered.publish) return found.inUse === 1
  return found.version?.state === 'in_review' || found.version?.state === 'published'
}

/** Writes nothing. */
export async function skillStanding(
  api: Hub,
  offered: Offered,
  headers?: () => Record<string, string>,
): Promise<Standing> {
  const found = await read(api, offered, headers)
  if (!found.ok) return found
  return { ok: true, state: done(offered, found) ? 'kept' : 'open' }
}

/** Safe to repeat: it goes on from what the hub has of version 1. */
export async function keepSkill(api: Hub, offered: Offered): Promise<Standing> {
  const { scope, name, text, publish } = offered
  const params = { path: { name, version: 1 }, query: { scope } }
  let found = await read(api, offered)
  if (!found.ok) return found
  if (!found.version) {
    const saved = await outcome(
      api.PUT('/api/v1/skills/{name}/versions/{version}', {
        params,
        body: { files: [{ path: 'SKILL.md', text }] },
      }),
    )
    if (!saved.ok) return refused(() => problemText(saved))
    // Read again: the digest is of what the hub keeps.
    found = await read(api, offered)
    if (!found.ok) return found
  }
  if (done(offered, found)) return { ok: true, state: 'kept' }
  const { version } = found
  if (!version) return refused(() => problemText({ status: 409, code: 'wrong_state' }))
  if (version.state === 'rejected') {
    return refused(() => t('library.skillRejected'))
  }
  if (publish && typeof version.resourceId !== 'string') {
    return refused(() => problemText({ status: 409, code: 'label_moved' }))
  }
  const take = (step: 'submit' | 'publish') =>
    outcome(
      api.POST('/api/v1/skills/{name}/versions/{version}/steps', {
        params,
        body: { step, sha256: version.sha256 },
      }),
    )
  if (version.state === 'draft') {
    const sent = await take('submit')
    if (!sent.ok) return refused(() => problemText(sent))
  }
  if (!publish) return { ok: true, state: 'kept' }
  if (version.state !== 'published') {
    const published = await take('publish')
    if (!published.ok) return refused(() => problemText(published))
  }
  const used = await outcome(
    useSkillVersion(api, offered, {
      version: 1,
      moves: found.moves,
      resource_id: version.resourceId,
    }),
  )
  if (!used.ok) return refused(() => problemText(used))
  return { ok: true, state: 'kept' }
}
