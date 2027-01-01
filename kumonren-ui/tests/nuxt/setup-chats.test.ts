import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { nextTick } from 'vue'
import SetupChat from '~/components/SetupChat.vue'
import type { Setup } from '~/utils/setup'
import { hubStandIn, json } from '../hubStandIn'

const set = (kind: string) => ({ kind, url: '', token_set: true })

/** The chat form of a setup that says this about the chats. */
async function open(said: object) {
  const hub = hubStandIn({ 'PUT /api/v1/setup/chat': [json({ revision: 1 }, 202)] })
  vi.stubGlobal('fetch', hub.fetch)
  const form = await mountSuspended(SetupChat, {
    props: {
      setup: said as Setup,
      busy: false,
      captureAccess: () => new AbortController().signal,
    },
  })
  const turnOff = async () => {
    const off = form.findAll('button').find((button) => button.text() === 'Turn this chat off')
    await off!.trigger('click')
    await flushPromises()
    return hub.to('PUT', '/api/v1/setup/chat').map(({ body }) => body)
  }
  return { form, turnOff }
}

afterEach(() => vi.unstubAllGlobals())

describe('several chats', () => {
  it('shows the chats that work and turns off only the chosen one', async () => {
    const { form, turnOff } = await open({ chats: [set('mattermost'), set('telegram')] })
    expect(form.text()).toContain('Connected: Mattermost, Telegram.')
    form.getComponent({ name: 'USelect' }).vm.$emit('update:modelValue', 'telegram')
    await nextTick()
    expect(await turnOff()).toEqual([{ kind: 'telegram', off: true }])
  })

  it('turns off the chat of a hub with one chat by the only request it knows', async () => {
    // Such a hub answers no `chats`.
    const { form, turnOff } = await open({ chat: set('slack') })
    expect(form.text()).toContain('Slack')
    expect(await turnOff()).toEqual([{ kind: 'none' }])
  })
})
