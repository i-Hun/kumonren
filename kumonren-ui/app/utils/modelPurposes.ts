import type { Client } from 'openapi-fetch'
import type { components, paths } from '~/types/api'
import { outcome } from './outcome'

type Hub = Client<paths>
export type ModelPurposes = components['responses']['ModelPurposes']['content']['application/json']

export function readModelPurposes(
  api: Hub,
  team: string | null,
  headers: Record<string, string> = {},
) {
  return outcome(
    team === null
      ? api.GET('/api/v1/model-purposes', { headers })
      : api.GET('/api/v1/teams/{team}/model-purposes', { params: { path: { team } }, headers }),
  )
}

export function setBoardModel(api: Hub, team: string | null, model: string | null, key: string) {
  const header = { 'idempotency-key': key }
  const body = { model }
  return outcome(
    team === null
      ? api.POST('/api/v1/board/model', { params: { header }, body })
      : api.POST('/api/v1/teams/{team}/board/model', { params: { path: { team }, header }, body }),
  )
}

/** Replaces the ordered backups. The card's own model is set with the board. */
export function setPurposeBackups(
  api: Hub,
  team: string | null,
  purpose: components['schemas']['ModelPurposeChange']['purpose'],
  model: string | null,
  backups: string[],
  key: string,
) {
  const header = { 'idempotency-key': key }
  const body = { purpose, model, backups }
  return outcome(
    team === null
      ? api.POST('/api/v1/model-purposes', { params: { header }, body })
      : api.POST('/api/v1/teams/{team}/model-purposes', {
          params: { path: { team }, header },
          body,
        }),
  )
}

export function setPurposeModel(
  api: Hub,
  team: string | null,
  purpose: components['schemas']['ModelPurpose'],
  model: string | null,
  key: string,
) {
  if (purpose === 'card') return setBoardModel(api, team, model, key)
  const header = { 'idempotency-key': key }
  const body = { purpose, model }
  return outcome(
    team === null
      ? api.POST('/api/v1/model-purposes', { params: { header }, body })
      : api.POST('/api/v1/teams/{team}/model-purposes', {
          params: { path: { team }, header },
          body,
        }),
  )
}
