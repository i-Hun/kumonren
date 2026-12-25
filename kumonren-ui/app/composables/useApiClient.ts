import createClient, { defaultPathSerializer, type ClientOptions } from 'openapi-fetch'
import type { paths } from '~/types/api'

/** The client of `/api/v1`, typed by `docs/openapi.json`. */
export function useApiClient(options?: ClientOptions) {
  return createClient<paths>({ pathSerializer, ...options })
}

/** The hub compares a path as it is written, and the ids of approvals have a colon. */
const pathSerializer: typeof defaultPathSerializer = (path, values) =>
  defaultPathSerializer(path, values).replaceAll('%3A', ':')
