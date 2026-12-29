import type { Page } from '@playwright/test'
import { expect, test as base } from './fixtures'
import { stand } from './companyStand'

export const test = base.extend({
  launchOptions: [
    async ({ launchOptions }, use) => {
      await stand((pin) =>
        use({ ...launchOptions, args: [`--ignore-certificate-errors-spki-list=${pin}`] }),
      )
    },
    { scope: 'worker', timeout: 180_000 },
  ],
})

export const companyOptions = {
  baseURL: 'https://127.0.0.1:4461',
  company: 'https://localhost:4461/authorize',
}

export async function signInAs(person: Page, name: string) {
  await person.context().addCookies([{ name: 'name', value: name, url: 'https://localhost:4461' }])
  await person.goto('/app/memory')
  await person.getByRole('link', { name: 'Sign in with your company account' }).click()
  await person.getByRole('link', { name: 'Continue as Sam' }).click()
  await expect(person.getByRole('heading', { name: 'Memory', level: 1 })).toBeVisible()
  return person.evaluate(async () => {
    const me = (await (await fetch('/api/v1/me')).json()) as { person: { id: string } }
    return me.person.id
  })
}
