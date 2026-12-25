import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import NewConversation from '~/pages/index.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

describe('the start page', () => {
  it.each([
    ['full', 'It sends and changes things without asking you first.'],
    ['reversible', 'It asks you before it does what cannot be taken back, such as sending.'],
    ['read', 'It asks you before it sends or changes anything.'],
  ])('says when the agent asks with autonomy %s', async (autonomy, said) => {
    const agents = { model: 'm-1', models: ['m-1'], teams: [], profile: 'guided', autonomy }
    const standIn = hubStandIn({ 'GET /api/v1/agents': [json(agents)] })
    vi.stubGlobal('fetch', standIn.fetch)
    useSessionStore().$patch({ status: 'in', person: { id: 'local', name: 'Ada' } })
    const page = await mountSuspended(NewConversation)
    await vi.waitFor(() => expect(page.text()).toContain(said))
    page.unmount()
  })
})
