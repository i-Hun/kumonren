import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import DefaultLayout from '~/layouts/default.vue'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, listed, page, refused } from '../hubStandIn'

afterEach(() => {
  useConversationsStore().forget()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

it('does not read the list while the person signs in again', async () => {
  const hub = hubStandIn({
    'GET /api/v1/sessions': [page([listed('one')]), refused('unauthorized', 401)],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'POST /api/v1/browser-session': [refused('unauthorized', 401)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  session.$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  const shown = await mountSuspended(DefaultLayout)
  await flushPromises()
  await session.expired()
  await session.signIn('wrong')
  vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible')
  document.dispatchEvent(new Event('visibilitychange'))
  await flushPromises()

  expect(session.problem).toBe('This is not the token of this hub.')
  expect(hub.to('GET', '/api/v1/sessions')).toHaveLength(1)
  shown.unmount()
})
