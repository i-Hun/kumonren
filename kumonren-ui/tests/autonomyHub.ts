import { mountSuspended } from '@nuxt/test-utils/runtime'
import { DOMWrapper, flushPromises, type VueWrapper } from '@vue/test-utils'
import { expect, vi } from 'vitest'
import AutonomyPage from '~/pages/autonomy.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from './hubStandIn'

const ids = {
  cards: ['stuck', 'ask', 'idea', 'plan', 'grow', 'model', 'drop', 'review'],
  outside: ['undo', 'final', 'send', 'machine'],
  conversations: ['chat', 'message', 'sched'],
  learning: ['mem', 'skill'],
}
type Mode = 'limited' | 'full' | 'yolo'
const decides = (mode: Mode, id: string) =>
  mode === 'limited'
    ? ['grow', 'undo', 'mem', 'skill'].includes(id)
    : mode === 'yolo' || !['final', 'machine'].includes(id)
type Fields = { value?: string; changed?: boolean; locked?: string | null }

export function settings(
  mode: Mode = 'limited',
  differ: Record<string, Fields> = {},
  tools: { tool: string; value: string }[] = [],
  hasModeResetOverrides = false,
) {
  const aspects = Object.entries(ids).flatMap(([group, list]) =>
    list.map((id) => ({
      id,
      group,
      value: decides(mode, id) ? 'agent' : 'ask',
      changed: false,
      locked: null,
      ...differ[id],
    })),
  )
  const changes = aspects.filter((one) => one.changed).length
  return json({ mode, changes, aspects, tools, hasModeResetOverrides })
}

export const mounted: VueWrapper[] = []
export const done = () => new Response(null, { status: 204 })
export const body = new DOMWrapper(document.body)
export const waiting = '/api/v1/autonomy/waiting'
export const installation = (autonomy: string) =>
  json({ autonomy, models: [], model: null, profile: '', teams: [], mattermost: false })

export function start(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn({
    'GET /api/v1/agents': [installation('full')],
    [`GET ${waiting}`]: [json({ cards: 0 })],
    'GET /api/v1/autonomy/delegation': [json({ max_depth: 1 })],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  return hub
}

export async function show(component: Parameters<typeof mountSuspended>[0], options = {}) {
  const shown = await mountSuspended(component, { attachTo: document.body, ...options })
  mounted.push(shown)
  await flushPromises()
  return shown
}

export async function opened() {
  const page = await show(AutonomyPage)
  await vi.waitFor(() => expect(page.find('[role="radio"]').exists()).toBe(true))
  return page
}

export async function unfold(page: VueWrapper) {
  await page
    .findAll('button')
    .find((one) => one.text() === 'Fine tuning')!
    .trigger('click')
  await flushPromises()
}

export const choice = (page: VueWrapper, name: string, value: string) =>
  page.get(`[role="radiogroup"][aria-label="${name}"] [role="radio"][value="${value}"]`)
export const button = (page: VueWrapper, text: string) =>
  page.findAll('button').find((one) => one.text() === text)

export function cleanUp() {
  mounted.splice(0).forEach((one) => one.unmount())
  document.body.innerHTML = ''
  vi.unstubAllGlobals()
}
