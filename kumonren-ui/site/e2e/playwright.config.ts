import { defineConfig, devices } from '@playwright/test'

const port = 4471
const url = `http://127.0.0.1:${port}/kumonren/`

// Checks the files that `pnpm site:build` wrote.
export default defineConfig({
  testDir: '.',
  outputDir: '../../test-results/site',
  fullyParallel: true,
  // The longest pages take their time under the accessibility check.
  timeout: 60_000,
  forbidOnly: !!process.env.CI,
  use: { baseURL: url },
  webServer: { command: 'node serve.ts', url, env: { PORT: String(port) } },
  projects: [
    {
      name: 'desktop',
      use: { ...devices['Desktop Chrome'], viewport: { width: 1440, height: 900 } },
    },
    { name: 'phone', use: { ...devices['Pixel 7'], viewport: { width: 390, height: 844 } } },
    { name: 'small phone', use: { ...devices['Pixel 7'], viewport: { width: 320, height: 640 } } },
  ],
})
