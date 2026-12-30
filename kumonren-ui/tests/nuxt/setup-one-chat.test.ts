import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { describe, expect, it, vi } from 'vitest'
import SetupChat from '~/components/SetupChat.vue'
import type { Setup } from '~/utils/setup'
import { hubStandIn, json } from '../hubStandIn'

describe('the chat of a hub that knows only one', () => {
  // What such a hub answers: no `chats`.
  const setup = { chat: { kind: 'slack', url: '', token_set: true } } as unknown as Setup

  it('shows it, and turns it off with the only request such a hub knows', async () => {
    const hub = hubStandIn({ 'PUT /api/v1/setup/chat': [json({ revision: 1 }, 202)] })
    vi.stubGlobal('fetch', hub.fetch)
    const form = await mountSuspended(SetupChat, {
      props: { setup, busy: false, captureAccess: () => new AbortController().signal },
    })
    expect(form.text()).toContain('Slack')
    await form
      .findAll('button')
      .find((button) => button.text() === 'Turn this chat off')!
      .trigger('click')
    await flushPromises()
    expect(hub.to('PUT', '/api/v1/setup/chat').map(({ body }) => body)).toEqual([{ kind: 'none' }])
    vi.unstubAllGlobals()
  })
})
