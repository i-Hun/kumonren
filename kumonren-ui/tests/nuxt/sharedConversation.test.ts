import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import ConversationList from '~/components/ConversationList.vue'
import ConversationView from '~/components/ConversationView.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { conversation, done, hubStandIn, json, listed, page, turn } from '../hubStandIn'

const path = '/api/v1/sessions/one'

afterEach(() => {
  useChatStore().forget()
  useConversationsStore().forget()
  vi.unstubAllGlobals()
})

async function open(channel: string | null, ...turns: Parameters<typeof conversation>) {
  const hub = hubStandIn({
    'GET /api/v1/sessions': [page([listed('one', { title: 'Compare the offers', channel })])],
    [`GET ${path}`]: [json({ ...conversation(...turns), channel })],
    [`POST ${path}/turns/t1/stop`]: [json({ state: 'stopping' })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const shown = await mountSuspended(ConversationView, {
    props: { address: { team: null, name: 'one' } },
  })
  await flushPromises()
  const button = (text: string) => shown.findAll('button').find((one) => one.text() === text)
  return { hub, shown, button }
}

it('only shows a conversation of a shared thread, and names its channel', async () => {
  const { shown, button } = await open('offers', done('Hello'), null)
  expect(shown.text()).toContain('Hello')
  expect(shown.get('[role=note]').text()).toContain('offers')
  expect(shown.find('textarea').exists()).toBe(false)
  expect(button('Branch from this message')).toBeUndefined()
  expect(button('Branch from this reply')).toBeUndefined()
  expect(button('Cancel')).toBeUndefined()
  expect(button('Stop')).toBeUndefined()
  shown.unmount()
})

it('still stops what runs in a shared thread', async () => {
  const { hub, shown, button } = await open('offers', turn())
  await button('Stop')!.trigger('click')
  await flushPromises()
  expect(hub.to('POST', `${path}/turns/t1/stop`)).toHaveLength(1)
  shown.unmount()
})

it('lets the person write in any other conversation', async () => {
  const { shown, button } = await open(null, done('Hello'), null)
  expect(shown.find('[role=note]').exists()).toBe(false)
  expect(shown.find('textarea').exists()).toBe(true)
  expect(button('Branch from this reply')).toBeDefined()
  expect(button('Cancel')).toBeDefined()
  shown.unmount()
})

it('names the channel in the list', async () => {
  const hub = hubStandIn({
    'GET /api/v1/sessions': [
      page([
        listed('one', { channel: 'offers' }),
        listed('two', { title: 'My own' }),
        // A hub that does not name the channel yet.
        listed('three', { title: 'Old', channel: undefined }),
      ]),
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useConversationsStore().load()
  const shown = await mountSuspended(ConversationList)
  await flushPromises()
  const [shared, ...own] = shown.findAll('li')
  expect(shared!.text()).toContain('in the channel offers')
  expect(own).toHaveLength(2)
  for (const one of own) expect(one.text()).not.toContain('channel')
  shown.unmount()
})
