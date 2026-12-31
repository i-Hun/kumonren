import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import CardThreadPost from '~/components/CardThreadPost.vue'
import ThreadDestinations from '~/components/ThreadDestinations.vue'
import TriggerCreate from '~/components/TriggerCreate.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const destination = {
  id: 'd1',
  chat: 'Mattermost',
  channel: 'c1',
  channel_name: 'release',
  thread: 'root1',
  team: 'ops',
}
const channel = { id: 'c1', name: 'release', chat: 'Mattermost', private: false, allowed: false }
const list = (...destinations: object[]) => json({ destinations })
const done = () => new Response(null, { status: 204 })

let page: VueWrapper

afterEach(() => {
  page?.unmount()
  vi.unstubAllGlobals()
})

function hub(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = hubStandIn(routes)
  vi.stubGlobal('fetch', standIn.fetch)
  useSessionStore().$patch({ administrator: true })
  return standIn
}

async function admin(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = hub({
    'GET /api/v1/shared-chats': [json({ enabled: false, channels: [{ ...channel, team: null }] })],
    'GET /api/v1/teams': [json({ teams: ['ops'], may_create: false })],
    ...routes,
  })
  page = await mountSuspended(ThreadDestinations)
  await flushPromises()
  return standIn
}

const select = (label: string) =>
  page
    .findAllComponents({ name: 'USelect' })
    .find((one) => one.find(`[aria-label="${label}"]`).exists())!

async function choose(label: string, value: string) {
  select(label).vm.$emit('update:modelValue', value)
  await flushPromises()
}

describe('thread destinations of an administrator', () => {
  it('says that nothing is posted by default and adds a thread', async () => {
    const standIn = await admin({
      'GET /api/v1/thread-destinations': [list(), list(destination)],
      'POST /api/v1/thread-destinations': [json({ id: 'd1' })],
    })
    expect(page.text()).toContain('Nothing is posted to team threads by default')
    await choose('Channel', 'c1')
    await page.get('input').setValue('root1')
    await choose('Team', 'ops')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(standIn.to('POST', '/api/v1/thread-destinations')[0]!.body).toEqual({
      channel: 'c1',
      thread: 'root1',
      team: 'ops',
    })
    expect(page.text()).toContain('release')
    expect(page.text()).toContain('root1')
  })

  it('removes a thread', async () => {
    const standIn = await admin({
      'GET /api/v1/thread-destinations': [list(destination), list()],
      'DELETE /api/v1/thread-destinations/d1': [done],
    })
    await page.get('button[aria-label="Remove thread root1 of release"]').trigger('click')
    await flushPromises()
    expect(standIn.to('DELETE', '/api/v1/thread-destinations/d1')).toHaveLength(1)
    expect(page.text()).toContain('Nothing is posted to team threads by default')
  })
})

describe('a schedule of a team', () => {
  async function form(destinations: object[]) {
    const standIn = hub({
      'GET /api/v1/thread-destinations': [list(...destinations)],
      'GET /api/v1/sessions': [json({ sessions: [], active: [], next_cursor: null })],
    })
    page = await mountSuspended(TriggerCreate, {
      props: {
        team: 'ops',
        busy: false,
        change: async (send: () => Promise<{ ok: boolean }>) => (await send()).ok,
      },
    })
    await flushPromises()
    return standIn
  }

  it('offers no thread to a team without one', async () => {
    const standIn = await form([])
    expect(standIn.to('GET', '/api/v1/thread-destinations')[0]!.query).toEqual({ team: 'ops' })
    expect(page.text()).not.toContain('Post to team thread')
  })

  it('posts to the chosen thread from a new conversation', async () => {
    const standIn = await form([destination])
    standIn.asked.length = 0
    vi.stubGlobal(
      'fetch',
      hubStandIn({
        'POST /api/v1/triggers': [
          (asked) => {
            standIn.asked.push(asked)
            return json({ id: 't1' })()
          },
        ],
      }).fetch,
    )
    await choose('Post to team thread', 'd1')
    await page.get('input[placeholder="Morning report"]').setValue('Nightly')
    await page.get('textarea').setValue('Look at the logs')
    await page.get('input[type="datetime-local"]').setValue('2027-01-04T09:00')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(standIn.asked[0]!.body).toMatchObject({
      team: 'ops',
      destination: 'd1',
      report: 'chat',
      conversation: null,
    })
  })
})

describe('the result of a card', () => {
  const files = [
    { id: 'f1', name: 'chosen.txt', bytes: 1 },
    { id: 'f2', name: 'left-out.txt', bytes: 1 },
  ]
  const path = '/api/v1/teams/ops/board/t1'

  async function card(destinations: object[], answer = json({ posted: true })) {
    const standIn = hub({
      'GET /api/v1/thread-destinations': [list(...destinations)],
      [`GET ${path}/files`]: [json({ files })],
      [`POST ${path}/thread`]: [answer],
    })
    page = await mountSuspended(CardThreadPost, { props: { team: 'ops', task: 't1' } })
    await flushPromises()
    return standIn
  }

  it('is not offered to a team without a thread', async () => {
    await card([])
    expect(page.text()).not.toContain('Post result to thread')
  })

  it('posts only the files that the person ticks', async () => {
    const standIn = await card([destination])
    const boxes = page.findAll('button[role="checkbox"]')
    expect(boxes.map((box) => box.attributes('aria-checked'))).toEqual(['false', 'false'])
    await choose('Thread', 'd1')
    await boxes[0]!.trigger('click')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(standIn.to('POST', `${path}/thread`)[0]!.body).toEqual({
      destination: 'd1',
      files: ['f1'],
    })
    expect(page.text()).toContain('Posted to the thread.')
  })

  it('says why it was not posted', async () => {
    await card([destination], refused('chat_failed', 502))
    await choose('Thread', 'd1')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(page.text()).toContain('The chat did not take the whole post')
    expect(page.text()).not.toContain('Posted to the thread.')
  })
})
