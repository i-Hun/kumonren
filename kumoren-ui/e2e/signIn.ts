import { readFileSync } from 'node:fs'
import { expect, type Page } from '@playwright/test'

/** The token of the hub that `deploy/compose/up.sh` started. */
function token(): string {
  const env = readFileSync(new URL('../../deploy/compose/.env', import.meta.url), 'utf8')
  return /^KUMOREN_TOKEN=(.+)$/m.exec(env)![1]!
}

/** Signs the local user in. */
export async function signIn(page: Page) {
  const signedIn = await page.request.post('/api/v1/browser-session', { data: { token: token() } })
  expect(signedIn.ok()).toBe(true)
}
