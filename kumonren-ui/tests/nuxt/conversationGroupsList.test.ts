import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import ConversationList from '~/components/ConversationList.vue'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, listed, page } from '../hubStandIn'

const list = 'GET /api/v1/sessions'
const mounted: VueWrapper[] = []

function start(routes: Parameters<typeof hubStandIn>[0]) {
  vi.stubGlobal('fetch', hubStandIn(routes).fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
}

async function showList() {
  await useConversationsStore().load()
  const shown = await mountSuspended(ConversationList, { attachTo: document.body })
  mounted.push(shown)
  await flushPromises()
  return shown
}

afterEach(() => {
  for (const shown of mounted.splice(0)) shown.unmount()
  useConversationsStore().forget()
  vi.unstubAllGlobals()
})

describe('the groups of the list of conversations', () => {
  const working = listed('run', {
    title: 'Price list',
    state: 'working',
    step: { kind: 'tool', tool: 'bash', text: null },
    cost: { settled_micro: 23_100, held_micro: 0 },
    agent: 'company/buyer',
  })
  const waiting = listed('ask', {
    title: 'Quotes',
    state: 'waiting',
    step: { kind: 'approval', tool: 'send_email', text: null },
    unread: true,
  })
  const failed = listed('bad', { title: 'Import', state: 'failed' })

  it('has three groups with what each row is doing', async () => {
    start({ [list]: [page([failed, working], null, [working, waiting])] })
    const shown = await showList()

    expect(shown.findAll('h2').map((head) => head.text())).toEqual([
      'Waiting for you 1',
      'Working now 1',
      'Everything else',
    ])
    const rows = shown.findAll('li').map((row) => row.text())
    expect(rows).toHaveLength(3)
    expect(rows[0]).toContain('Allow send_email?')
    expect(rows[1]).toContain('Running bash')
    expect(rows[1]).toContain('company/buyer')
    expect(rows[1]).toContain('$0.0231')
    expect(rows[2]).toContain('Failed')
    // Said once, and inside the link, where tabbing through the rows finds it.
    const said = shown
      .findAll('li')
      .map((row) => row.findAll('a .sr-only').map((one) => one.text()))
    expect(said).toEqual([['New'], [], []])
    expect(shown.find('[aria-label="New"]').exists()).toBe(false)
  })

  it('translates active rows in place without changing conversation titles or tool names', async () => {
    start({ [list]: [page([working, waiting], null, [working, waiting])] })
    const shown = await showList()
    const { $i18n } = useNuxtApp()
    const previous = $i18n.locale.value
    try {
      expect(shown.text()).toContain('Allow send_email?')
      $i18n.locale.value = 'ru'
      await flushPromises()
      const rows = shown.findAll('li').map((row) => row.text())
      expect(rows[0]).toContain('Разрешить send_email?')
      expect(rows[0]).toContain('Quotes')
      expect(rows[1]).toContain('Выполняется bash')
      expect(rows[1]).toContain('Price list')
      expect(shown.get('a .sr-only').text()).toBe('Новое')
    } finally {
      $i18n.locale.value = previous
    }
  })

  it('shows a localized relative interval alongside the same timestamp', async () => {
    const at = new Date(Date.now() - 21 * 60_000).toISOString()
    start({ [list]: [page([{ ...working, last_message_at: at }], null, [])] })
    const shown = await showList()
    const { locale } = useNuxtApp().$i18n
    const previous = locale.value
    try {
      expect(shown.get('time').attributes('title')).toBe('21 minutes ago')
      locale.value = 'ru'
      await flushPromises()
      expect(shown.get('time').attributes('title')).toBe('21 минуту назад')
      expect(shown.get('time').attributes('datetime')).toBe(at)
    } finally {
      locale.value = previous
    }
  })

  it('keeps the focus on a row that goes to another group', async () => {
    start({
      [list]: [
        page([working, failed], null, [working]),
        page([{ ...working, state: 'waiting' }, failed], null, []),
      ],
    })
    const shown = await showList()
    shown.find<HTMLElement>('li a').element.focus()
    await useConversationsStore().refresh()
    await flushPromises()

    expect(shown.find('h2').text()).toBe('Waiting for you 1')
    expect(document.activeElement).toBe(shown.find('li a').element)
  })
})
