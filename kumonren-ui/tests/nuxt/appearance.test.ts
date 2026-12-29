import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { beforeEach, expect, it, vi } from 'vitest'
import Appearance from '~/pages/appearance.vue'
import { colorKey, readColor } from '~/utils/look'
import { palette } from '~/utils/palette'

const lead = () => document.documentElement.style.getPropertyValue('--lead')
const radio = (value: string) => `input[type=radio][value="${value}"]`

beforeEach(() => {
  useLook().value = '#1a5fe0'
  localStorage.clear()
})

it('sets every variable of a chosen color, saves it and reads it again', async () => {
  const page = await mountSuspended(Appearance)
  await page.get(radio('#0b7a75')).setValue()
  for (const [name, value] of Object.entries(palette('#0b7a75', false))) {
    expect(document.documentElement.style.getPropertyValue(name), name).toBe(value)
  }
  expect(readColor()).toBe('#0b7a75')
  // Another name of the key would lose every saved choice.
  expect(localStorage.getItem('main-color')).toBe('#0b7a75')
  page.unmount()
})

it('takes a color of one’s own, and says when it is none', async () => {
  const page = await mountSuspended(Appearance)
  const field = page.get('#own-color')
  await field.setValue('C2297F')
  expect(lead()).toBe('#c2297f')

  await field.setValue('#12345')
  const problem = page.get('[role=alert]')
  expect(problem.text()).toBe('Six digits, like #1a5fe0')
  expect(field.attributes('aria-describedby')).toBe(problem.attributes('id'))
  expect(lead()).toBe('#c2297f')
  expect(readColor()).toBe('#c2297f')
  page.unmount()
})

it('gives blue for a stored value that is no color', () => {
  localStorage.setItem(colorKey, 'red; }')
  expect(readColor()).toBe('#1a5fe0')
})

it('follows another tab', async () => {
  localStorage.setItem(colorKey, '#6d43d9')
  window.dispatchEvent(new StorageEvent('storage', { key: colorKey }))
  await flushPromises()
  expect(lead()).toBe('#6d43d9')
})

it('saves nothing when it only follows', async () => {
  localStorage.setItem(colorKey, '#0b7a75')
  const save = vi.spyOn(localStorage, 'setItem')
  window.dispatchEvent(new StorageEvent('storage', { key: colorKey }))
  await flushPromises()
  expect(lead()).toBe('#0b7a75')
  expect(save).not.toHaveBeenCalled()

  localStorage.clear()
  window.dispatchEvent(new StorageEvent('storage', { key: null }))
  await flushPromises()
  expect(localStorage.getItem(colorKey)).toBeNull()
  save.mockRestore()
})
