import { describe, expect, it } from 'vitest'
import { wavFile } from '../../app/utils/wav'

describe('a recording as a WAV file', () => {
  it('has the plain header of the hub and its samples', async () => {
    const file = wavFile(new Float32Array([0, 1, -1, 2]))
    expect(file.type).toBe('audio/wav')
    const view = new DataView(await file.arrayBuffer())
    const text = (at: number) =>
      String.fromCharCode(...new Uint8Array(view.buffer.slice(at, at + 4)))
    expect([text(0), text(8), text(12), text(36)]).toEqual(['RIFF', 'WAVE', 'fmt ', 'data'])
    expect([view.getUint32(4, true), view.getUint32(40, true)]).toEqual([44, 8])
    // PCM, mono, 16 000 samples and 32 000 bytes a second, 16 bits.
    const format = [20, 22, 32, 34].map((at) => view.getUint16(at, true))
    expect(format).toEqual([1, 1, 2, 16])
    expect([view.getUint32(24, true), view.getUint32(28, true)]).toEqual([16_000, 32_000])
    // What is too loud is cut, not wrapped around.
    const samples = [44, 46, 48, 50].map((at) => view.getInt16(at, true))
    expect(samples).toEqual([0, 32_767, -32_767, 32_767])
  })
})
