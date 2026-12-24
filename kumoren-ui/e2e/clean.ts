import { expect, test as base } from '@playwright/test'

export { expect }

// Every test fails on a violation of the content security policy, on a console
// error and on a request that leaves the origin of the hub.
export const test = base.extend<{ mayBeMissing: boolean; clean: null }>({
  // Chromium reports a 404 of a request as a console error. A test that asks for
  // something that may not be there yet says so.
  mayBeMissing: [false, { option: true }],
  clean: [
    async ({ page, baseURL, mayBeMissing }, use) => {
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
        const missing =
          message.text().includes('status of 404') &&
          message.location().url.includes('/api/v1/skills/')
        if (message.type() === 'error' && !(mayBeMissing && missing)) {
          problems.push(`console: ${message.text()}`)
        }
      })
      page.on('pageerror', (error) => problems.push(`error: ${error.message}`))
      page.on('request', (request) => {
        const url = new URL(request.url())
        if (url.protocol !== 'data:' && url.origin !== origin) problems.push(`foreign: ${url}`)
      })
      await use(null)
      expect(problems).toEqual([])
    },
    { auto: true },
  ],
})
