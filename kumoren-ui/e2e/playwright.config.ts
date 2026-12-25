import { defineConfig } from '@playwright/test'

// Runs against a real hub: its headers and its delivery are under test.
const baseURL = process.env.E2E_BASE_URL ?? 'http://127.0.0.1:4000'
const executablePath = process.env.E2E_CHROMIUM

export default defineConfig({
  testDir: '.',
  // Only an external hub supplies a token before stack.ts prepares the local stack.
  testIgnore: process.env.E2E_TOKEN ? ['**/company.spec.ts'] : [],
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
