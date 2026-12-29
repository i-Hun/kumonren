/** The one format that the hub takes for dictation: WAV, mono, 16 bits. */
export const sampleRate = 16_000

/** The longest recording that the hub takes. */
export const recordingSeconds = 300

/** Samples from -1 to 1 as a WAV file with the plain header of 44 bytes. */
export function wavFile(samples: Float32Array): Blob {
  const bytes = samples.length * 2
  const view = new DataView(new ArrayBuffer(44 + bytes))
  const text = (at: number, value: string) => {
    for (let i = 0; i < value.length; i += 1) view.setUint8(at + i, value.charCodeAt(i))
  }
  text(0, 'RIFF')
  view.setUint32(4, 36 + bytes, true)
  text(8, 'WAVEfmt ')
  view.setUint32(16, 16, true)
  // PCM, one channel.
  view.setUint16(20, 1, true)
  view.setUint16(22, 1, true)
  view.setUint32(24, sampleRate, true)
  view.setUint32(28, sampleRate * 2, true)
  view.setUint16(32, 2, true)
  view.setUint16(34, 16, true)
  text(36, 'data')
  view.setUint32(40, bytes, true)
  samples.forEach((sample, i) => {
    const clipped = Math.max(-1, Math.min(1, sample))
    view.setInt16(44 + i * 2, clipped * 0x7fff, true)
  })
  return new Blob([view], { type: 'audio/wav' })
}

/**
 * What the browser has recorded between these seconds, in the format of the hub.
 * `null`: no sound.
 */
export async function speechFile(recording: Blob, from = 0, to = Infinity): Promise<Blob | null> {
  const context = new AudioContext()
  try {
    const heard = await context.decodeAudioData(await recording.arrayBuffer())
    const seconds = Math.min(to, heard.duration) - from
    const length = Math.min(Math.ceil(seconds * sampleRate), recordingSeconds * sampleRate)
    if (length <= 0) return null
    // Renders at the rate of the hub and mixes the channels into one.
    const offline = new OfflineAudioContext(1, length, sampleRate)
    const source = offline.createBufferSource()
    source.buffer = heard
    source.connect(offline.destination)
    source.start(0, from)
    const rendered = await offline.startRendering()
    return wavFile(rendered.getChannelData(0))
  } finally {
    await context.close()
  }
}
