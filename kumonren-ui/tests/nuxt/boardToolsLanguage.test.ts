import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { expect, it } from 'vitest'
import TaskHistory from '~/components/TaskHistory.vue'
import { boardPeople } from '../boardPeople'

it('names the history of a card in the chosen language', async () => {
  const history = [
    { change: 'create', who: 'agent', at: 1_700_000_000, detail: null },
    { change: 'priority', who: 'hub', at: 1_700_000_100, detail: 'high' },
  ]
  const page = await mountSuspended(TaskHistory, {
    props: { history, people: boardPeople(), personal: true },
  })
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  const text = () => page.text().replace(/\s+/g, ' ')
  try {
    expect(text()).toContain('priority high by the hub')
    locale.value = 'ru'
    await flushPromises()
    expect(text()).toContain('История')
    expect(text()).toContain('создание — агент')
    expect(text()).toContain('приоритет высокий — хаб')
  } finally {
    locale.value = previous
    page.unmount()
  }
})
