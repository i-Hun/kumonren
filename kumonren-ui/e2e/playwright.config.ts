import { defineConfig } from '@playwright/test'

// Runs against a real hub: its headers and its delivery are under test.
const baseURL = process.env.E2E_BASE_URL ?? 'http://localhost:4000'
const executablePath = process.env.E2E_CHROMIUM
// An external personal hub cannot compare reports. A hub with the smoke
// reports and the same local token can serve that test separately.
const testIgnore: string[] = []
if (process.env.E2E_TOKEN) {
  testIgnore.push('**/company.spec.ts', '**/composeOrigin.spec.ts')
  if (!process.env.E2E_COMPARISON_URL) testIgnore.push('**/comparison.spec.ts')
}

export default defineConfig({
  testDir: '.',
  testIgnore,
  globalSetup: './stack.ts',
  workers: 1,
  timeout: 60_000,
  expect: { timeout: 15_000 },
  reporter: process.env.CI ? [['list'], ['github']] : [['list']],
  use: {
    baseURL,
    locale: 'en-US',
    colorScheme: 'light',
    screenshot: 'only-on-failure',
    ...(executablePath ? { launchOptions: { executablePath } } : {}),
  },
})
