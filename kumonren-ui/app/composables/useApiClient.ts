import createClient, { type ClientOptions } from 'openapi-fetch'
import type { paths } from '~/types/api'

/** The client of `/api/v1`, typed by `docs/openapi.json`. */
export function useApiClient(options?: ClientOptions) {
  return createClient<paths>(options)
}
