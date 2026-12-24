import { describe, expect, it } from 'vitest'
import { useApiClient } from '~/composables/useApiClient'

describe('useApiClient', () => {
  it('calls the operation of the specification on the given origin', async () => {
    const asked: string[] = []
    const api = useApiClient({
      baseUrl: 'http://hub.test',
      fetch: async (request) => {
        asked.push(`${request.method} ${request.url}`)
        return new Response('{}', { headers: { 'content-type': 'application/json' } })
      },
    })

    await api.GET('/api/v1/sessions/{name}', { params: { path: { name: 'a b' } } })

    expect(asked).toEqual(['GET http://hub.test/api/v1/sessions/a%20b'])
  })
})
