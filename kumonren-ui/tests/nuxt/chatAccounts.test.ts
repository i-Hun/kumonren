import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import Mattermost from '~/pages/mattermost.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

afterEach(() => vi.unstubAllGlobals())

const page = async (chats: { chat: string; name: string }[]) => {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'ada', name: 'Ada' }, form_key: 'key-1' })],
    'GET /api/v1/agents': [json({ mattermost: true, chat: chats.map((c) => c.name).join(', ') })],
    'GET /api/v1/mattermost': [json({ not_sent: null, chats })],
    'DELETE /api/v1/mattermost': [() => new Response(null, { status: 204 })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const mounted = await mountSuspended(Mattermost)
  await flushPromises()
  return { hub, page: mounted }
}

const labels = (page: VueWrapper) => page.findAll('button').flatMap((button) => button.text() || [])

it('unlinks the account of one chat when the hub has several', async () => {
  const { hub, page: shown } = await page([
    { chat: 'slack', name: 'Slack' },
    { chat: 'telegram', name: 'Telegram' },
  ])
  expect(labels(shown)).toEqual(['Get a code', 'Unlink Slack', 'Unlink Telegram'])
  const telegram = shown.findAll('button').find((button) => button.text() === 'Unlink Telegram')
  await telegram!.trigger('click')
  await flushPromises()
  expect(hub.to('DELETE', '/api/v1/mattermost')[0]!.query).toEqual({ chat: 'telegram' })
  expect(shown.text()).toContain('Your Telegram account is not linked.')
})

it('has one button for the one chat', async () => {
  const { page: shown } = await page([{ chat: 'slack', name: 'Slack' }])
  expect(labels(shown)).toEqual(['Get a code', 'Unlink'])
})
