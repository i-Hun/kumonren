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
    await api.POST('/api/v1/sessions/{name}/turns/{turn_id}/approvals/{id}', {
      params: { path: { name: 'one', turn_id: 't1', id: 'send:1/2' } },
      body: { decision: 'approve', action_digest: 'sha256:1' },
    })

    expect(asked).toEqual([
      'GET http://hub.test/api/v1/sessions/a%20b',
      // The hub does not know the id with an escaped colon.
      'POST http://hub.test/api/v1/sessions/one/turns/t1/approvals/send:1%2F2',
    ])
  })
})
