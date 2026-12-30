import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { it } from 'vitest'

it('keeps cancelled native startup alive through unmount until the browser releases it', () => {
  // The isolated process asserts reachability, late abort, and cleanup with V8 GC enabled.
  const probe = fileURLToPath(new URL('../wakeLifetimeProbe.mjs', import.meta.url))
  execFileSync(process.execPath, ['--expose-gc', probe], { encoding: 'utf8', timeout: 15_000 })
}, 20_000)
