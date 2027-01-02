import { mountSuspended } from '@nuxt/test-utils/runtime'
import { DOMWrapper, flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import type { Checkpoints } from '~/types/chat'
import SandboxCheckpoints from '~/components/SandboxCheckpoints.vue'
import { hubStandIn, json, refused } from '../hubStandIn'

const path = '/api/v1/sessions/one/checkpoints'
const saved = (id: string, turn_id: string, time: number, message: string) => ({
  id,
  turn_id,
  time,
  message,
  before_restore: id.includes('undo'),
})
const listed: Checkpoints = {
  checkpoints: [
    saved('t2', 't2', 1_798_000_000, 'Rename the report'),
    saved('t1.undo-5', 't1', 1_797_000_000, 'First draft'),
  ],
  missed: [],
  task_id: null,
}
const changes = {
  files: [{ status: 'changed', path: 'report.md' }],
  patch: '-old line\n+new line',
  cut: false,
}

let mounted: { unmount: () => void } | undefined
afterEach(() => {
  mounted?.unmount()
  mounted = undefined
  document.body.innerHTML = ''
  vi.unstubAllGlobals()
})

const body = () => document.body.textContent ?? ''

async function press(text: string) {
  const button = [...document.body.querySelectorAll('button')].find((one) =>
    one.textContent?.includes(text),
  )
  expect(button, text).toBeDefined()
  await new DOMWrapper(button!).trigger('click')
  await flushPromises()
}

async function open(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn(routes)
  vi.stubGlobal('fetch', hub.fetch)
  mounted = await mountSuspended(SandboxCheckpoints, {
    props: { conversation: 'one' },
    attachTo: document.body,
  })
  await press('Checkpoints')
  return hub
}

it('lists the checkpoints and shows what changed since one', async () => {
  await open({
    [`GET ${path}`]: [json(listed)],
    [`GET ${path}/t2`]: [json(changes)],
  })
  expect(body()).toContain('Rename the report')
  expect(body()).toContain('Saved before a restore')
  await press('Rename the report')
  expect(body()).toContain('report.md')
  expect(body()).toContain('+new line')
  await press('All checkpoints')
  expect(body()).toContain('First draft')
})

it('restores only after a confirmation and reads the list again', async () => {
  const hub = await open({
    [`GET ${path}`]: [json(listed)],
    [`GET ${path}/t2`]: [json(changes)],
    [`POST ${path}/t2/restore`]: [json({})],
  })
  await press('Rename the report')
  await press('Restore')
  expect(body()).toContain('current files are saved first')
  expect(hub.to('POST', `${path}/t2/restore`)).toHaveLength(0)
  await press('Restore files')
  expect(hub.to('POST', `${path}/t2/restore`)).toHaveLength(1)
  expect(body()).toContain('Restored.')
  expect(hub.to('GET', path)).toHaveLength(2)
})

it('says why it cannot restore', async () => {
  await open({
    [`GET ${path}`]: [json(listed)],
    [`GET ${path}/t2`]: [json(changes)],
    [`POST ${path}/t2/restore`]: [refused('turn_running', 409)],
  })
  await press('Rename the report')
  await press('Restore')
  await press('Restore files')
  expect(document.body.querySelector('[role="alert"]')?.textContent).toContain('not finished')
  expect(body()).not.toContain('Restored.')
})

it('says that there is no sandbox, and that there are no checkpoints', async () => {
  await open({ [`GET ${path}`]: [refused('no_sandbox', 409)] })
  expect(body()).toContain('no sandboxes')
  mounted?.unmount()
  document.body.innerHTML = ''
  await open({ [`GET ${path}`]: [json({ checkpoints: [], missed: [], task_id: null })] })
  expect(body()).toContain('No checkpoints yet')
})

it('does not stay busy after a restore that ends while another checkpoint is open', async () => {
  let end = () => {}
  const held = new Promise<void>((resolve) => (end = resolve))
  await open({
    [`GET ${path}`]: [json(listed)],
    [`GET ${path}/t2`]: [json(changes)],
    [`GET ${path}/t1.undo-5`]: [json(changes)],
    [`POST ${path}/t2/restore`]: [() => held.then(() => json({})())],
  })
  await press('Rename the report')
  await press('Restore')
  await press('Restore files')
  await press('All checkpoints')
  await press('First draft')
  end()
  await flushPromises()
  await press('Restore')
  const cancel = [...document.body.querySelectorAll('button')].find((one) =>
    one.textContent?.includes('Cancel'),
  )
  expect(cancel?.disabled).toBe(false)
})

it('shows several checkpoints of one turn and when nothing was saved', async () => {
  const message = 'Move the service'
  const missed = { turn_id: 't3', message }
  const hub = await open({
    [`GET ${path}`]: [
      json({
        ...listed,
        checkpoints: [saved('later', 't3', 3000, message), saved('t3', 't3', 1000, message)],
        missed: [
          { ...missed, time: 4000, too_large: false },
          { ...missed, time: 2000, too_large: true },
        ],
      }),
    ],
    [`GET ${path}/later`]: [json(changes)],
  })
  const rows = [...document.body.querySelectorAll('[role="dialog"] li')]
  expect(rows.map((row) => row.querySelector('button') !== null)).toEqual([
    false,
    true,
    false,
    true,
  ])
  expect(rows[0]!.textContent).toContain('it failed or took too long')
  expect(rows[2]!.textContent).toContain('too many files')
  await new DOMWrapper(rows[1]!.querySelector('button')!).trigger('click')
  await flushPromises()
  expect(hub.to('GET', `${path}/later`)).toHaveLength(1)
})

it('says that only nothing was saved, and not that there are no checkpoints', async () => {
  const missed = [{ turn_id: 't3', time: 1, message: 'Move', too_large: true }]
  await open({ [`GET ${path}`]: [json({ checkpoints: [], missed, task_id: null })] })
  expect(body()).toContain('Not saved')
  expect(body()).not.toContain('No checkpoints yet')
})

it('speaks of the files of the card in the conversation of a card', async () => {
  await open({
    [`GET ${path}`]: [json({ ...listed, task_id: 'card-1' })],
    [`GET ${path}/t2`]: [json(changes)],
  })
  expect(body()).toContain('The files of this card')
  expect(body()).not.toContain('All your conversations share')
  await press('Rename the report')
  await press('Restore')
  expect(body()).toContain('all files of this card')
  expect(body()).not.toContain('other conversations')
})
