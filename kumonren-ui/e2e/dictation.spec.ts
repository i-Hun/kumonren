import { expect, signIn, test } from './fixtures'

// A microphone that the browser plays itself, and no question about it.
const args = ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream']
const executablePath = process.env.E2E_CHROMIUM
test.use({
  permissions: ['microphone'],
  launchOptions: { args, ...(executablePath ? { executablePath } : {}) },
})

test('spoken words are written into the field, and the person sends them', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)

  await page.getByRole('button', { name: 'Dictate' }).click()
  const finish = page.getByRole('button', { name: 'Stop recording' })
  await expect(finish).toBeVisible()
  // Long enough for the recorder to have sound.
  await page.waitForTimeout(1000)
  await finish.click()

  const field = page.getByRole('textbox', { name: 'Message' })
  await expect(field).toHaveValue('These words were spoken')
  await expect(page.getByRole('button', { name: 'Send', exact: true })).toBeEnabled()
})
