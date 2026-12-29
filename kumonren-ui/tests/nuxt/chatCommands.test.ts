import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import ConversationView from '~/components/ConversationView.vue'
import { useChatStore } from '~/stores/chat'
import { conversation, done, hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const path = '/api/v1/sessions/one'

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

async function open(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn({
    'GET /api/v1/agents': [
      json({
        model: 'm-1',
        models: ['m-1'],
        profile: 'guided',
        teams: [],
        mattermost: false,
        company_sign_in: false,
        autonomy: 'full',
      }),
    ],
    'GET /api/v1/sessions': [json({ sessions: [], active: [], next_cursor: null })],
    [`GET ${path}`]: [json(conversation(done('Hello')))],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  const page = await mountSuspended(ConversationView, {
    props: { address: { team: null, name: 'one' } },
  })
  await flushPromises()
  const write = async (text: string) => {
    await page.get('textarea').setValue(text)
    await page.get('form').trigger('submit')
    await flushPromises()
  }
  const box = () => page.get('textarea').element.value
  return { hub, page, write, box }
}

it('puts the taken-back message into the box and keeps the key over a lost reply', async () => {
  const { hub, page, write, box } = await open({
    [`POST ${path}/undo`]: [noAnswer, json({ text: 'Message 1', files: [] })],
  })
  await write('/undo')
  expect(box()).toBe('/undo')
  await write('/undo')
  expect(box()).toBe('Message 1')
  const keys = hub.to('POST', `${path}/undo`).map((asked) => asked.headers.get('idempotency-key'))
  expect(keys).toHaveLength(2)
  expect(keys[0]).toBe(keys[1])
  expect(hub.to('POST', `${path}/messages`)).toHaveLength(0)
  page.unmount()
})

it('attaches the files of the taken-back message again', async () => {
  const file = { id: 'f'.repeat(32), name: 'plan.pdf', bytes: 7, turn_id: null }
  const { hub, page, write, box } = await open({
    [`POST ${path}/undo`]: [json({ text: 'Message 1', files: [file] })],
    [`POST ${path}/messages`]: [json({ sequence: 2, replayed: false }, 202)],
  })
  await write('/undo')
  expect(box()).toBe('Message 1')
  expect(page.get('form').element.parentElement!.textContent).toContain('plan.pdf')
  await write('Message 1')
  expect(hub.to('POST', `${path}/messages`)[0]!.body).toMatchObject({ files: [file.id] })
  page.unmount()
})

it('hides what was taken back', async () => {
  const read = conversation(done('Kept'), done('Gone'))
  read.messages[1]!.undone = true
  const { page } = await open({ [`GET ${path}`]: [json(read)] })
  expect(page.text()).toContain('Message 1')
  expect(page.text()).not.toContain('Message 2')
  page.unmount()
})

it('retries, lists the commands and says why it cannot summarise', async () => {
  const { hub, page, write, box } = await open({
    [`POST ${path}/retry`]: [json({ sequence: 2, replayed: false }, 202)],
    [`POST ${path}/compact`]: [refused('nothing_to_compact', 409)],
  })
  await write('/retry')
  expect(hub.to('POST', `${path}/retry`)).toHaveLength(1)
  expect(box()).toBe('')
  await write('/help')
  expect(page.get('footer [role="status"]').text()).toContain('/compact')
  await write('/compact')
  expect(page.get('footer [role="alert"]').text()).toContain('nothing to summarise')
  expect(hub.to('POST', `${path}/messages`)).toHaveLength(0)
  page.unmount()
})
