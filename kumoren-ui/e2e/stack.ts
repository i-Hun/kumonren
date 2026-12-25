import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { setTimeout } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'

const deploy = fileURLToPath(new URL('../../deploy/compose/', import.meta.url))
const overlay = fileURLToPath(new URL('compose.yaml', import.meta.url))

function compose(...rest: string[]) {
  execFileSync('docker', ['compose', '--project-directory', deploy, ...rest], { stdio: 'inherit' })
}

/**
 * The stack of `deploy/compose/up.sh` compares reports and its model does not
 * stream. For the tests its hub becomes one with the personal agent and
 * `provider.ts`. With `E2E_TOKEN` the hub is ready and nothing is changed.
 */
export default async function prepare() {
  if (process.env.E2E_TOKEN) return
  const settings = readFileSync(`${deploy}.env`, 'utf8')
  const token = /^KUMOREN_TOKEN=(.+)$/m.exec(settings)?.[1]
  if (!token) throw new Error(`no KUMOREN_TOKEN in ${deploy}.env: run deploy/compose/up.sh first`)
  process.env.E2E_TOKEN = token
  const files = ['-f', `${deploy}compose.yaml`, '-f', overlay]
  const up = ['up', '--detach', '--wait', '--no-deps']
  compose(...files, ...up, 'e2e-provider', 'hub', 'engine')
  // Linux confirms the addresses of new containers after a second or two, and
  // Chromium drops its requests when the addresses of the computer change.
  await setTimeout(5000)
  // CI reads the logs of this hub after a failure and drops the stack anyway.
  if (process.env.CI) return
  return () => {
    compose(...files, 'rm', '--stop', '--force', 'e2e-provider')
    compose(...up, 'hub', 'engine')
  }
}
