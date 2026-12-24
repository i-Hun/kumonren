import { mountSuspended } from '@nuxt/test-utils/runtime'
import { describe, expect, it } from 'vitest'
import Home from '~/pages/index.vue'
import NotFound from '~/pages/[...path].vue'

describe('home page', () => {
  it('says that the interface is being built and links to the current pages', async () => {
    const page = await mountSuspended(Home)

    expect(page.text()).toContain('The new interface is being built')
    // Outside the base path of this application: a full page load from the hub.
    expect(page.find('a').attributes('href')).toBe('/')
  })
})

describe('unknown address', () => {
  it('says that there is no such page', async () => {
    const page = await mountSuspended(NotFound, { route: '/nothing/here' })

    expect(page.text()).toContain('There is no such page')
  })
})
