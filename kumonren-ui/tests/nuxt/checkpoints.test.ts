import { mountSuspended } from '@nuxt/test-utils/runtime'
import { DOMWrapper, flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import SandboxCheckpoints from '~/components/SandboxCheckpoints.vue'
import { hubStandIn, json, refused } from '../hubStandIn'

const path = '/api/v1/sessions/one/checkpoints'
const listed = {
  checkpoints: [
    { id: 't2', time: 1_798_000_000, message: 'Rename the report', before_restore: false },
    { id: 't1.undo-5', time: 1_797_000_000, message: 'First draft', before_restore: true },
  ],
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
  await open({ [`GET ${path}`]: [json({ checkpoints: [] })] })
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
