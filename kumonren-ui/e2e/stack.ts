import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { setTimeout } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'

const deploy = fileURLToPath(new URL('../../deploy/compose/', import.meta.url))
const overlay = fileURLToPath(new URL('compose.yaml', import.meta.url))
const personal = fileURLToPath(new URL('personal.yaml', import.meta.url))
const base = ['-f', `${deploy}compose.yaml`]
const files = [...base, '-f', overlay]
const up = ['up', '--detach', '--wait', '--no-deps']

function compose(...rest: string[]) {
  execFileSync('docker', ['compose', '--project-directory', deploy, ...rest], { stdio: 'inherit' })
}

export async function start(agent: 'personal' | 'comparison') {
  // Reset the reports directly on the file that defines them.
  const settings = agent === 'personal' ? [...base, '-f', personal, '-f', overlay] : files
  compose(...settings, ...up, 'e2e-provider', 'hub', 'engine')
  // Linux confirms the addresses of new containers after a second or two, and
  // Chromium drops its requests when the addresses of the computer change.
  await setTimeout(5000)
}

/** Use the local images of deploy/compose/up.sh, or leave an external hub alone. */
export default async function prepare() {
  if (process.env.E2E_TOKEN) return
  const settings = readFileSync(`${deploy}.env`, 'utf8')
  const token = /^KUMONREN_TOKEN=(.+)$/m.exec(settings)?.[1]
  if (!token) throw new Error(`no KUMONREN_TOKEN in ${deploy}.env: run deploy/compose/up.sh first`)
  process.env.E2E_TOKEN = token
  await start('personal')
  // CI reads the logs of this hub after a failure and drops the stack anyway.
  if (process.env.CI) return
  return () => {
    compose(...files, 'rm', '--stop', '--force', 'e2e-provider')
    compose(...up, 'hub', 'engine')
  }
}
