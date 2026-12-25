import { begin, expect, test } from './fixtures'
import { start } from './stack'

// Report mode belongs to the whole hub, not to one conversation. Restore the
// personal agent even when the test fails. Never reconfigure an external hub.
test.use({
  baseURL: async ({ baseURL }, use) => {
    const external = process.env.E2E_COMPARISON_URL
    if (external) return use(external)
    try {
      await start('comparison')
      await use(baseURL)
    } finally {
      await start('personal')
    }
  },
})

test('the comparison shows its sources and keeps the private draft apart', async ({ page }) => {
  await begin(page, 'Compare the reports')

  await expect(page.getByText('total_sessions_delta: 10 → 10 (change: 0)')).toBeVisible()
  await expect(page.getByText('S-1 · returns: added')).toBeVisible()
  await expect(page.getByText('smoke-b · /rows/0/returns = 1')).toBeVisible()
  await page.getByText(/\d+ steps, \$0\.00022/).click()
  await expect(page.getByText('Document read: smoke-a')).toBeVisible()
  await expect(page.getByText('Document read: smoke-b')).toBeVisible()

  const full = page.locator('details').filter({ hasText: 'Full answer' }).locator('pre')
  await expect(full).toBeHidden()
  await page.getByText('Full answer').click()
  await expect(full).toBeVisible()
  expect(JSON.parse(await full.innerText())).toEqual({
    aggregates: [
      {
        name: 'total_sessions_delta',
        unit: 'sessions',
        value_a: 10,
        value_b: 10,
        value: 0,
        delta_pct: 0,
      },
    ],
    deltas: [
      {
        store: 'S-1',
        field: 'returns',
        kind: 'added',
        value_b: 1,
        citations: [{ report: 'smoke-b', pointer: '/rows/0/returns', value: 1 }],
      },
    ],
  })

  const draft = page.getByText('Synthetic draft.')
  await expect(draft).toBeHidden()
  await page.getByText('Private draft').click()
  await expect(draft).toBeVisible()
})
