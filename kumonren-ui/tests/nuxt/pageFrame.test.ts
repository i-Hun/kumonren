import { mountSuspended } from '@nuxt/test-utils/runtime'
import { DOMWrapper, flushPromises } from '@vue/test-utils'
import { expect, it, vi } from 'vitest'
import PageFrame from '~/components/PageFrame.vue'

const menu = () => new DOMWrapper(document.body).find('[role=dialog]')

it('closes the menu after the choice of the page that is open', async () => {
  const shown = await mountSuspended(PageFrame, { route: '/', props: { title: 'Page' } })
  await shown.find('button[aria-label=Menu]').trigger('click')
  await vi.waitFor(() => expect(menu().exists()).toBe(true))
  // Something that is not a link leaves it open.
  await menu().find('nav').trigger('click')
  await flushPromises()
  expect(menu().attributes('data-state')).toBe('open')
  await menu().find('a[href$="/app/"]').trigger('click')

  await vi.waitFor(() => expect(menu().exists()).toBe(false))
  shown.unmount()
})
