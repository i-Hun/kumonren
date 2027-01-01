import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import SandboxDiagnostics from '~/components/SandboxDiagnostics.vue'
import type { components } from '~/types/api'
import { hubStandIn, json, refused } from '../hubStandIn'

type Report = components['schemas']['SandboxDiagnostics']

const killed: Report = {
  state: 'broken',
  recorded: true,
  current: {
    phase: 'Failed',
    reason: null,
    restarts: 0,
    container: {
      state: 'ended',
      end: {
        reason: 'OOMKilled',
        exit_code: 137,
        signal: null,
        finished_at: '2026-12-24T12:00:00Z',
      },
    },
    last_end: null,
  },
  previous: null,
}

let dialog: VueWrapper

async function open(
  routes: Parameters<typeof hubStandIn>[0],
  person?: { id: string; name: string },
) {
  const standIn = hubStandIn(routes)
  vi.stubGlobal('fetch', standIn.fetch)
  dialog = await mountSuspended(SandboxDiagnostics, {
    props: { person },
    attachTo: document.body,
  })
  await dialog.get('button').trigger('click')
  await flushPromises()
  return standIn
}

const shown = () => document.body.textContent ?? ''

afterEach(() => {
  dialog.unmount()
  document.body.innerHTML = ''
  vi.unstubAllGlobals()
})

describe('the sandbox dialog', () => {
  it('tells how it ended and that no earlier end is known', async () => {
    const hub = await open({ 'GET /api/v1/sandbox': [json(killed)] })
    await vi.waitFor(() => expect(shown()).toContain('OOMKilled'))
    expect(shown()).toContain('Exit code 137')
    expect(shown()).toContain('Broken. The next use starts it again.')
    expect(shown()).toContain('No earlier end is known.')
    expect(hub.to('GET', '/api/v1/sandbox')).toHaveLength(1)
  })

  it('does not take a lack of details for good health', async () => {
    const report: Report = { state: 'running', recorded: false, current: null, previous: null }
    await open({ 'GET /api/v1/sandbox': [json(report)] })
    await vi.waitFor(() => expect(shown()).toContain('keeps no details'))
    expect(shown()).not.toContain('Exit code')
  })

  it('asks for the sandbox of the named person', async () => {
    const hub = await open(
      { 'GET /api/v1/people/bob/sandbox': [json(killed)] },
      { id: 'bob', name: 'Bob' },
    )
    await vi.waitFor(() => expect(shown()).toContain('Sandbox of Bob'))
    expect(hub.to('GET', '/api/v1/people/bob/sandbox')).toHaveLength(1)
  })

  it('keeps what is not known apart from zero', async () => {
    const run = killed.current!
    const unknown: Report = {
      ...killed,
      current: {
        ...run,
        restarts: null,
        container: {
          state: 'ended',
          end: { reason: null, exit_code: null, signal: null, finished_at: null },
        },
      },
      previous: run,
    }
    await open({ 'GET /api/v1/sandbox': [json(unknown)] })
    await vi.waitFor(() => expect(shown()).toContain('Exit code not reported'))
    expect(shown()).toContain('Not reported')
    // The one before did say zero restarts.
    expect(shown()).toContain('Restarts0')
  })

  it('says that a hub has no sandboxes', async () => {
    await open({ 'GET /api/v1/sandbox': [refused('no_sandbox', 409)] })
    await vi.waitFor(() => expect(shown()).toContain('This hub has no sandboxes.'))
  })
})
