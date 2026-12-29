import { describe, expect, it } from 'vitest'
import { newer, presets, waitUntilLive } from '../../app/utils/setup'

describe('setup of a personal installation', () => {
  it('offers Ollama on the host of the computer', () => {
    expect(presets.find((one) => one.id === 'ollama')?.url).toBe(
      'http://host.docker.internal:11434/v1',
    )
  })

  it('tells only of a release newer than the installed one', () => {
    expect(newer('1.9.0', '1.10.0')).toBe(true)
    expect(newer('v1.2.0', '1.2.0')).toBe(false)
    expect(newer('2.0.0', '1.9.9')).toBe(false)
    expect(newer('1.2.0', null)).toBe(false)
  })

  it('waits over the restart until the new revision is live', async () => {
    const answers = [
      null,
      { revision: 3, live: false },
      { revision: 2, live: true },
      { revision: 3, live: true },
    ]
    let reads = 0
    const found = await waitUntilLive(
      async () => answers[reads++] ?? null,
      3,
      async () => {},
    )
    expect(found).toEqual({ revision: 3, live: true })
    expect(reads).toBe(4)
  })

  it('stops waiting when there is no longer permission to read setup', async () => {
    let checks = 0
    const found = await waitUntilLive(
      () => (++checks === 1 ? Promise.resolve(null) : null),
      1,
      async () => {},
      5,
    )
    expect(found).toBeNull()
    expect(checks).toBe(2)
  })

  it('gives up when the hub does not come back', async () => {
    const found = await waitUntilLive(
      async () => null,
      1,
      async () => {},
      5,
    )
    expect(found).toBeNull()
  })
})
