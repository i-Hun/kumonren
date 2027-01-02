import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import McpServerCreate from '~/components/McpServerCreate.vue'
import { hubStandIn, json } from '../hubStandIn'

const draft = 'POST /api/v1/mcp-server-drafts'
const signedIn = 'POST /api/v1/mcp-server-drafts/signed-in'
const oldUrl = 'https://mail.example/mcp'
const newUrl = 'https://mail.example/changed'
const oldLink = 'https://login.example/authorize?stale'
const newLink = 'https://login.example/authorize?fresh'

const oldDraft = {
  name: 'mail',
  url: oldUrl,
  text: JSON.stringify({ url: oldUrl, protocol: '2026-07-28', key: 'shared', tools: [] }),
}

describe('reading tools before adding a server', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it.each(['discovery', 'sign-in restoration'])(
    'waits for obsolete %s before reading a changed address',
    async (pending) => {
      const restoring = pending === 'sign-in restoration'
      const late = Promise.withResolvers<Response>()
      const fresh = json({ sign_in: newLink })
      const hub = hubStandIn({
        [draft]: restoring ? [fresh] : [() => late.promise, fresh],
        ...(restoring && { [signedIn]: [() => late.promise] }),
      })
      vi.stubGlobal('fetch', hub.fetch)
      const form = await mountSuspended(McpServerCreate, {
        props: { teams: [], taken: [], busy: false, change: vi.fn() },
        route: restoring ? '/mcp-servers?sign_in=done' : '/mcp-servers',
      })
      const address = form.get('input[placeholder="https://mcp.example/mcp"]')
      const submit = async () => {
        await form.get('form').trigger('submit')
        await flushPromises()
      }
      if (!restoring) {
        await form.get('input[placeholder="crm"]').setValue('mail')
        await address.setValue(oldUrl)
        await submit()
      }
      const first = restoring ? signedIn : draft
      const requests = () => hub.asked.map(({ method, path }) => `${method} ${path}`)
      await vi.waitFor(() => expect(requests()).toEqual([first]))

      await form.get('input[placeholder="crm"]').setValue('mail')
      await address.setValue(newUrl)
      await submit()
      const requestsWhilePending = requests()
      late.resolve(json(restoring ? oldDraft : { sign_in: oldLink })())
      await flushPromises()
      expect(requestsWhilePending).toEqual([first])
      expect(form.find(`a[href="${oldLink}"]`).exists()).toBe(false)
      expect(form.text()).not.toContain('Add the server')
      expect(address.element).toHaveProperty('value', newUrl)

      await submit()
      expect(requests()).toEqual([first, draft])
      expect(hub.asked.at(-1)?.body).toEqual({ name: 'mail', url: newUrl })
      expect(form.get(`a[href="${newLink}"]`).text()).toBe('Sign in there')
    },
  )
})
