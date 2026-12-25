import { expect, signIn, test } from './fixtures'

// The hub refuses to shut the local user out.
test.use({ refusals: ['401 /api/v1/me', '409 /api/v1/people/local/access'] })

test('an administrator sees the people, and the local user stays', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)
  await page.getByRole('link', { name: 'People' }).click()
  await expect(page.getByRole('heading', { name: 'People', level: 1 })).toBeVisible()
  const row = page.getByRole('listitem').filter({ hasText: 'Local user' })
  await expect(row).toContainText('Administrator')

  await row.getByRole('button', { name: 'Shut out Local user' }).click()
  const dialog = page.getByRole('dialog', { name: 'Shut out Local user?' })
  await dialog.getByRole('button', { name: 'Shut out' }).click()

  await expect(page.getByRole('alert')).toHaveText('The local user cannot be shut out.')
  await expect(dialog).toBeHidden()
  // The dialog has closed and has not taken the focus back.
  await expect(page.getByRole('alert')).toBeFocused()
  await expect(row).toContainText('Administrator')
  await page.waitForLoadState('networkidle')
})
