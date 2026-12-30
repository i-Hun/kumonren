import { expect, test as base, type Page } from '@playwright/test'

/**
 * Every test fails on a violation of the content security policy, on a console
 * error and on a request that leaves the origin of the hub, except for
 * navigation to the company sign-in in the tests that use it.
 */
export const test = base.extend<{ clean: null; refusals: string[]; company: string }>({
  company: ['', { option: true }],
  // Refused requests that a test expects, as `401 /api/v1/me`. The browser
  // writes each of them to the console.
  refusals: [['401 /api/v1/me'], { option: true }],
  clean: [
    async ({ page, baseURL, refusals, company }, use) => {
      const problems: string[] = []
      const origin = new URL(baseURL!).origin
      await page.exposeFunction('reportViolation', (text: string) => problems.push(text))
      await page.addInitScript(() => {
        document.addEventListener('securitypolicyviolation', (event) => {
          const report = (window as unknown as { reportViolation: (text: string) => void })
            .reportViolation
          report(`policy: ${event.violatedDirective} ${event.blockedURI} ${event.sample}`)
        })
      })
      page.on('console', (message) => {
        if (message.type() !== 'error') return
        // A sandbox that starts changes the addresses of the computer. The page asks again.
        if (message.text().includes('net::ERR_NETWORK_CHANGED')) return
        const status = /status of (\d+)/.exec(message.text())?.[1]
        const { url } = message.location()
        const path = url.startsWith(origin) ? new URL(url).pathname : url
        if (status && refusals.includes(`${status} ${path}`)) return
        if (status === '404' && path === '/app/language-pack.json') return
        problems.push(`console: ${message.text()} ${path}`)
      })
      page.on('pageerror', (error) => problems.push(`error: ${error.message}`))
      page.on('request', (request) => {
        const url = new URL(request.url())
        if (request.isNavigationRequest() && url.origin + url.pathname === company) return
        if (url.protocol !== 'data:' && url.origin !== origin) problems.push(`foreign: ${url}`)
      })
      await use(null)
      expect(problems).toEqual([])
    },
    { auto: true },
  ],
})

export { expect }

/** Signs the local user in on the page that is open. */
export async function signIn(page: Page) {
  await page.getByLabel('Local access token').fill(process.env.E2E_TOKEN!)
  await page.getByRole('button', { name: 'Sign in' }).click()
  await expect(page.getByRole('button', { name: 'Sign out' })).toBeVisible()
}

export async function write(page: Page, text: string) {
  await page.getByRole('textbox', { name: 'Message' }).fill(text)
  await page.getByRole('button', { name: 'Send', exact: true }).click()
}

/** At the default level the agent answers its own questions about a task. */
export async function askMe(page: Page) {
  await page.goto('/app/autonomy')
  const limited = page.getByRole('radio', { name: /^Limited/ })
  await limited.click()
  await expect(limited).toBeChecked()
  await page.goto('/app/')
}

/** A new conversation that begins with this message. */
export async function begin(page: Page, text: string) {
  await page.goto('/app/')
  await signIn(page)
  await write(page, text)
  await expect(page).toHaveURL(/\/app\/c\/[0-9a-f]{32}$/)
}

/** A new team, open in members and settings. Only an administrator may make one. */
export async function createTeam(page: Page, team: string) {
  await page.goto('/app/teams')
  await page.getByRole('textbox', { name: 'Name of the new team' }).fill(team)
  await page.getByRole('button', { name: 'Create the team' }).click()
  await page
    .getByRole('listitem')
    .filter({ has: page.getByRole('link', { name: team, exact: true }) })
    .getByRole('link', { name: 'Members & settings' })
    .click()
}

/** Adds the person who is signed in to the team whose page is open. */
export async function joinTeam(page: Page) {
  const me = (await (await page.request.get('/api/v1/me')).json()) as { person: { name: string } }
  await page.getByRole('combobox', { name: 'Person' }).click()
  await page.getByRole('option', { name: me.person.name }).click()
  await page.getByRole('button', { name: 'Add', exact: true }).click()
  await expect(page.getByRole('combobox', { name: /^Role of / })).toHaveText('Member')
}

export async function joinNewTeam(page: Page, team: string) {
  await createTeam(page, team)
  await joinTeam(page)
}
