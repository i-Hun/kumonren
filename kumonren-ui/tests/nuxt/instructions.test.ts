import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import InstructionsPage from '~/pages/instructions.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const written = '2026-12-01T10:00:00Z'
const at = (version: number, text: string, earlier: unknown[] = []) =>
  json({ version, text, earlier, max_characters: 4000 })
const older = [{ version: 1, text: 'Answer in German.', written_at: written }]

/** A hub that answers the reads in turn, for a person who is signed in. */
function hub(reads: (() => Response)[], saved = json(null, 200)) {
  const standIn = hubStandIn({
    'GET /api/v1/instructions': reads,
    'PUT /api/v1/instructions': [saved],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  useSessionStore().formKey = 'key-1'
  return standIn
}

const box = 'textarea[aria-label="Instructions for your agent"]'

async function opened() {
  const page = await mountSuspended(InstructionsPage)
  await vi.waitFor(() => expect(page.find(box).exists()).toBe(true))
  return page
}

const text = (page: Awaited<ReturnType<typeof opened>>) =>
  (page.get(box).element as HTMLTextAreaElement).value

afterEach(() => vi.unstubAllGlobals())

describe('instructions', () => {
  it('saves a new text over the version that was read', async () => {
    const { to } = hub([at(2, 'Answer in French.', older), at(3, 'Be short.')])
    const page = await opened()
    expect(text(page)).toBe('Answer in French.')
    expect(page.get('button[type="submit"]').attributes('disabled')).toBeDefined()

    await page.get(box).setValue('Be short.')
    await page.get('form').trigger('submit')

    await vi.waitFor(() => expect(page.text()).toContain('Saved.'))
    const [asked] = to('PUT', '/api/v1/instructions')
    expect(asked?.body).toEqual({ text: 'Be short.', seen: 2 })
    expect(asked?.headers.get('x-form-key')).toBe('key-1')
  })

  it('takes an earlier text into the box', async () => {
    hub([at(2, 'Answer in French.', older)])
    const page = await opened()

    await page.get('button[aria-label="Use the text of version 1"]').trigger('click')

    expect(text(page)).toBe('Answer in German.')
    expect(page.get('button[type="submit"]').attributes('disabled')).toBeUndefined()
  })

  it('keeps what was typed when somebody else saved meanwhile', async () => {
    const { to } = hub([at(2, 'Answer in French.'), at(3, 'Theirs.')], refused('changed', 409))
    const page = await opened()
    await page.get(box).setValue('Mine.')

    await page.get('form').trigger('submit')

    await vi.waitFor(() => expect(page.text()).toContain('yours is not saved'))
    expect(page.text()).toContain('Theirs.')
    expect(text(page)).toBe('Mine.')
    // The next save is over the version that the person has now seen.
    await page.get('form').trigger('submit')
    await vi.waitFor(() => expect(to('PUT', '/api/v1/instructions')).toHaveLength(2))
    expect(to('PUT', '/api/v1/instructions')[1]?.body).toEqual({ text: 'Mine.', seen: 3 })
  })

  it('does not send a text that is too long', async () => {
    hub([at(0, '')])
    const page = await opened()

    await page.get(box).setValue('😀'.repeat(4001))

    expect(page.text()).toContain('4001 of 4000 characters')
    expect(page.get('button[type="submit"]').attributes('disabled')).toBeDefined()
    await page.get(box).setValue('😀'.repeat(4000))
    expect(page.get('button[type="submit"]').attributes('disabled')).toBeUndefined()
  })
})
