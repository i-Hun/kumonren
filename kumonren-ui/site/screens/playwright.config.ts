import { defineConfig } from '@playwright/test'

// Takes the pictures of `/screens/` from a new installation. The job `screens` of
// .github/workflows/pages.yml has the commands that start it.
export default defineConfig({
  testDir: '.',
  testMatch: 'take.ts',
  outputDir: '../../test-results/screens',
  workers: 1,
  timeout: 120_000,
  expect: { timeout: 30_000 },
  use: {
    baseURL: 'http://127.0.0.1:4000',
    locale: 'en-US',
    colorScheme: 'light',
    viewport: { width: 1440, height: 900 },
    deviceScaleFactor: 2,
  },
})
