import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { clearNuxtState } from '#imports'
import KeysPage from '~/pages/keys.vue'

const nightly = {
  id: 'k1',
  name: 'Nightly',
  team: null,
  agent: 'company/reporter',
  created_at: '2027-01-01T00:00:00Z',
  expires_at: '2027-04-01T00:00:00Z',
  used_at: null,
  state: 'works',
  limit_micro: 5_000_000,
  used_micro: 120_000,
}

const notifications = {
  url: 'https://hooks.example.com/in',
  failing_since: '2027-01-02T00:00:00Z',
  notifications: [],
}

type Change = { call: string; formKey: string | null; repeat: string | null; body: unknown }

/** A hub with this answer to a new key. It keeps every change it was asked for. */
function hub(made: () => Response, away = true, hook = secret): Change[] {
  const changes: Change[] = []
  vi.stubGlobal('fetch', async (request: Request) => {
    const call = `${request.method} ${new URL(request.url).pathname}`
    if (request.method !== 'GET') {
      const text = await request.clone().text()
      changes.push({
        call,
        formKey: request.headers.get('x-form-key'),
        repeat: request.headers.get('idempotency-key'),
        body: text ? JSON.parse(text) : undefined,
      })
    }
    if (call === 'GET /api/v1/me') {
      return json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })
    }
    if (call === 'GET /api/v1/keys') return json({ works_while_away: away, keys: [nightly] })
    if (call === 'POST /api/v1/keys') return made()
    if (call === 'GET /api/v1/keys/k1/notifications') return json(notifications)
    if (call === 'PUT /api/v1/keys/k1/notifications') return hook()
    return new Response(null, { status: 204 })
  })
  return changes
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  })
}

const secret = () => json({ id: 'k2', secret: 'shown-once', expires_at: nightly.expires_at })

async function open() {
  const page = await mountSuspended(KeysPage)
  await vi.waitFor(() => expect(page.text()).toContain('Nightly'))
  return page
}

afterEach(() => {
  vi.unstubAllGlobals()
  clearNuxtState()
})

describe('keys', () => {
  it('shows what a key asks and what it spent', async () => {
    hub(secret)
    const page = await open()
    expect(page.text()).toContain('Asks company/reporter.')
    expect(page.text()).toContain('Spent $0.12 of $5.00.')
    expect(page.text()).toContain('Never used.')
    expect(page.find('a[href$="/background"]').exists()).toBe(false)
  })

  it('makes a key and shows its secret', async () => {
    const changes = hub(secret)
    const page = await open()
    await page.get('input[placeholder="Nightly report"]').setValue('Alerts')
    await page.get('input[placeholder="ops"]').setValue('ops')
    await page.findAll('form').at(-1)!.trigger('submit')

    const shown = 'input[aria-label="Secret of the key"]'
    await vi.waitFor(() => expect(page.find(shown).exists()).toBe(true))
    expect((page.get(shown).element as HTMLInputElement).value).toBe('shown-once')
    expect(page.text()).toContain('/api/v1/teams/ops/sessions/first/messages')
    expect(changes).toHaveLength(1)
    expect(changes[0]).toMatchObject({ call: 'POST /api/v1/keys', formKey: 'key-1' })
    expect(changes[0]!.body).toEqual({
      name: 'Alerts',
      team: 'ops',
      agent: null,
      days: 90,
      limit_micro: 5_000_000,
    })
  })

  it('sends a try without an answer again as the same request', async () => {
    let tries = 0
    const changes = hub(() => (++tries === 1 ? json({ error: 'try_again' }, 503) : secret()))
    const page = await open()
    const form = page.findAll('form').at(-1)!
    await page.get('input[placeholder="Nightly report"]').setValue('Alerts')
    await form.trigger('submit')
    await vi.waitFor(() => expect(page.get('[role="alert"]').text()).toContain('busy'))
    await vi.waitFor(() =>
      expect(
        page.get('button[aria-label="Revoke Nightly"]').attributes('disabled'),
      ).toBeUndefined(),
    )
    await form.trigger('submit')
    await vi.waitFor(() => expect(page.text()).toContain('Copy the key now'))
    expect(changes).toHaveLength(2)
    expect(changes[0]!.repeat).toBeTruthy()
    expect(changes[1]!.repeat).toBe(changes[0]!.repeat)
  })

  it('revokes a key only after a second word', async () => {
    const changes = hub(secret)
    const page = await open()
    await page.get('button[aria-label="Revoke Nightly"]').trigger('click')
    expect(changes).toEqual([])
    const sure = page.findAll('button').find((button) => button.text() === 'Revoke for good')
    await sure!.trigger('click')
    await vi.waitFor(() => expect(changes[0]?.call).toBe('DELETE /api/v1/keys/k1'))
  })

  it('changes the limit', async () => {
    const changes = hub(secret)
    const page = await open()
    await page.get('button[aria-label="Change the limit of Nightly"]').trigger('click')
    await page.get('input[aria-label="New limit in dollars"]').setValue('0.5')
    await page.findAll('form')[0]!.trigger('submit')
    await vi.waitFor(() => expect(changes[0]?.body).toEqual({ limit_micro: 500_000 }))
    expect(changes[0]!.call).toBe('PUT /api/v1/keys/k1')
  })

  async function openNotifications() {
    const page = await open()
    await page.get('button[aria-label="Notifications of Nightly"]').trigger('click')
    const address = 'input[aria-label="Address for Nightly"]'
    await vi.waitFor(() =>
      expect((page.get(address).element as HTMLInputElement).value).toBe(notifications.url),
    )
    return { page, address }
  }

  it('sets where the program hears of its turns', async () => {
    const changes = hub(secret, true, () => json({ secret: 'whsec_once' }))
    const { page, address } = await openNotifications()
    expect(page.get('[role="status"]').text()).toContain('Nothing has arrived there since')
    await page.get(address).setValue(' https://hooks.example.com/new ')
    await page.findAll('form')[0]!.trigger('submit')
    const shown = 'input[aria-label="Secret of the signatures"]'
    await vi.waitFor(() => expect(page.find(shown).exists()).toBe(true))
    expect((page.get(shown).element as HTMLInputElement).value).toBe('whsec_once')
    expect(changes).toHaveLength(1)
    expect(changes[0]).toMatchObject({
      call: 'PUT /api/v1/keys/k1/notifications',
      formKey: 'key-1',
      body: { url: 'https://hooks.example.com/new' },
    })
  })

  it('says why an address was not taken', async () => {
    hub(secret, true, () => json({ error: 'host_not_listed' }, 422))
    const { page } = await openNotifications()
    await page.findAll('form')[0]!.trigger('submit')
    await vi.waitFor(() =>
      expect(page.get('[role="alert"]').text()).toBe('The operator has not allowed this host.'),
    )
    expect(page.find('input[aria-label="Secret of the signatures"]').exists()).toBe(false)
  })

  it('switches the notifications off', async () => {
    const changes = hub(secret)
    const { page } = await openNotifications()
    const off = page.findAll('button').find((button) => button.text() === 'Switch off')
    await off!.trigger('click')
    await vi.waitFor(() => expect(changes[0]?.call).toBe('DELETE /api/v1/keys/k1/notifications'))
  })

  it('says when keys stop with the browser', async () => {
    hub(secret, false)
    const page = await open()
    expect(page.get('[role="status"]').text()).toContain('only while you are signed in')
    expect(page.find('a[href$="/background"]').exists()).toBe(true)
  })
})
