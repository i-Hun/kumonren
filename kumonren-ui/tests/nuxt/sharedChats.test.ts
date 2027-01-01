import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import SharedChats from '~/components/SharedChats.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { ended, hubStandIn, json, refused } from '../hubStandIn'

const channels = {
  enabled: true,
  channels: [
    {
      id: 'c1',
      name: 'release',
      chat: 'Mattermost',
      private: true,
      allowed: false,
      team: null,
      files: false,
      approval: false,
    },
  ],
}

afterEach(() => vi.unstubAllGlobals())

async function shown(routes: Parameters<typeof hubStandIn>[0], chat = 'Mattermost') {
  useChatStore().$patch({
    agents: {
      model: 'm',
      models: ['m'],
      profile: 'guided',
      teams: [],
      mattermost: true,
      chat,
      company_sign_in: false,
      autonomy: 'full',
    },
  })
  const standIn = hubStandIn(routes)
  vi.stubGlobal('fetch', standIn.fetch)
  const session = useSessionStore()
  session.$patch({ administrator: true })
  const page = await mountSuspended(SharedChats)
  await flushPromises()
  return { page, standIn }
}

describe('shared channels', () => {
  it('lists the channels of the bot for an administrator', async () => {
    const { page } = await shown({
      'GET /api/v1/shared-chats': [json(channels)],
      'GET /api/v1/teams': [json({ teams: ['ops'], may_create: false })],
    })
    expect(page.text()).toContain('release')
    expect(page.text()).toContain('Private channel')
  })

  it('identifies shared Slack channels to an administrator', async () => {
    const { page } = await shown(
      {
        'GET /api/v1/shared-chats': [json(channels)],
        'GET /api/v1/teams': [json({ teams: [], may_create: false })],
      },
      'Slack',
    )
    expect(page.get('h2').text()).toBe('Shared Slack channels')
    expect(page.text()).toContain('release')
    expect(page.text()).toContain('Private channel')
  })

  it.each([
    ['Read attached text files', -2, { files: true }],
    ['Ask the sender before creating a card', -1, { approval: true }],
  ])('lets an administrator turn on "%s" for an allowed channel', async (label, at, setting) => {
    const allowed = { enabled: true, channels: [{ ...channels.channels[0], allowed: true }] }
    const { page, standIn } = await shown({
      'GET /api/v1/shared-chats': [json(allowed), json(allowed)],
      'GET /api/v1/teams': [json({ teams: [], may_create: false })],
      'PUT /api/v1/shared-chats/channels/c1': [() => new Response(null, { status: 204 })],
    })

    const box = page.findAll('[role="checkbox"]').at(at)!
    expect(box.attributes('aria-checked')).toBe('false')
    expect(page.text()).toContain(label)
    await box.trigger('click')
    await flushPromises()

    const [sent] = standIn.to('PUT', '/api/v1/shared-chats/channels/c1')
    expect(sent!.body).toEqual({ allowed: true, team: null, ...setting })
  })

  it('says of which chat a channel is when the hub has several', async () => {
    const { page } = await shown(
      {
        'GET /api/v1/shared-chats': [
          json({
            enabled: true,
            channels: [
              { ...channels.channels[0], chat: 'Slack' },
              { ...channels.channels[0], id: '-1', name: 'on call', chat: 'Telegram' },
            ],
          }),
        ],
        'GET /api/v1/teams': [json({ teams: [], may_create: false })],
      },
      'Slack, Telegram',
    )
    expect(page.text()).toContain('release (Slack)')
    expect(page.text()).toContain('on call (Telegram)')
  })

  it('helps an administrator find a Telegram group when none has been seen', async () => {
    const { page } = await shown(
      {
        'GET /api/v1/shared-chats': [json({ enabled: true, channels: [] })],
        'GET /api/v1/teams': [json({ teams: [], may_create: false })],
      },
      'Telegram',
    )
    expect(page.get('h2').text()).toBe('Shared Telegram groups')
    expect(page.text()).toContain('send a message the bot can see')
    expect(page.text()).not.toContain('channel')
  })

  it.each([
    ['with an error code', refused('not_found', 404)],
    ['without an error body', () => new Response(null, { status: 404 })],
  ] as const)('shows nothing for a 404 %s', async (_description, notFound) => {
    const { page } = await shown({ 'GET /api/v1/shared-chats': [notFound] })
    expect(page.text()).toBe('')
  })

  it('shows a service failure when shared channels cannot be loaded', async () => {
    const { page } = await shown({ 'GET /api/v1/shared-chats': [refused('try_again', 503)] })
    expect(page.get('[role="alert"]').text()).toContain('The hub cannot do this right now.')
  })

  it('keeps the channel list with a warning when a saved change cannot be re-read', async () => {
    const { page } = await shown({
      'GET /api/v1/shared-chats': [json(channels), refused('try_again', 503)],
      'GET /api/v1/teams': [json({ teams: ['ops'], may_create: false })],
      'PUT /api/v1/shared-chats': [ended],
    })

    await page.get('[role="checkbox"]').trigger('click')
    await flushPromises()

    expect(page.get('[role="alert"]').text()).toContain('The hub cannot do this right now.')
    expect(page.text()).toContain('release')
  })
})
