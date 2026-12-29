import { writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { sampleRate, wavFile } from '../app/utils/wav'
import { begin, expect, test } from './fixtures'

/** A hum in syllables, then silence. */
function sound(speech: number, silence: number): Promise<ArrayBuffer> {
  const samples = new Float32Array((speech + silence) * sampleRate)
  for (let at = 0; at < speech * sampleRate; at += 1) {
    const time = at / sampleRate
    const hum = [1, 2, 3, 4].reduce((sum, n) => sum + Math.sin(2 * Math.PI * 140 * n * time) / n, 0)
    samples[at] = 0.3 * hum * Math.abs(Math.sin(2 * Math.PI * 2 * time))
  }
  return wavFile(samples).arrayBuffer()
}

// What the browser plays as its microphone, again and again.
const speaker = join(tmpdir(), 'kumonren-speaker.wav')
await writeFile(speaker, Buffer.from(await sound(2, 5)))
const args = [
  '--use-fake-device-for-media-stream',
  '--use-fake-ui-for-media-stream',
  `--use-file-for-fake-audio-capture=${speaker}`,
]
const executablePath = process.env.E2E_CHROMIUM
test.use({
  permissions: ['microphone'],
  viewport: { width: 360, height: 740 },
  launchOptions: { args, ...(executablePath ? { executablePath } : {}) },
})

test('a person talks with the agent until they end it', async ({ page }) => {
  test.slow()
  // The hub of these tests has dictation but no speech server.
  await page.route('**/api/v1/me', async (route) => {
    const answer = await route.fetch()
    if (!answer.ok()) return route.fulfill({ response: answer })
    return route.fulfill({ response: answer, json: { ...(await answer.json()), speech: true } })
  })
  const read: unknown[] = []
  const answer = Buffer.from(await sound(1, 0))
  await page.route('**/api/v1/speech', (route) => {
    read.push(route.request().postDataJSON())
    return route.fulfill({ contentType: 'audio/wav', body: answer })
  })

  // Sign in on a wide window: on a phone "Sign out" is inside the closed menu.
  await page.setViewportSize({ width: 1280, height: 900 })
  await begin(page, 'Hello')
  await expect(page.getByText('You wrote: Hello')).toBeVisible()
  await expect(page.getByRole('status')).toHaveText('Ready')
  await page.setViewportSize({ width: 360, height: 740 })
  await page.getByRole('button', { name: 'Talk with the agent' }).click()
  const end = page.getByRole('button', { name: 'End the voice conversation' })
  await expect(end).toBeVisible()
  expect(await page.evaluate(() => document.scrollingElement!.scrollWidth)).toBeLessThanOrEqual(360)

  // Two rounds without a press.
  const replies = page.getByText('You wrote: These words were spoken')
  await expect(replies).toHaveCount(2, { timeout: 60_000 })
  expect(read[0]).toEqual({ text: 'You wrote: These words were spoken' })

  await end.click()
  await expect(page.getByRole('button', { name: 'Talk with the agent' })).toBeVisible()
})
