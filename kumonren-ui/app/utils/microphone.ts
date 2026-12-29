import { voiceActivity } from './voiceActivity'
import { recordingSeconds } from './wav'

/** How often the level is measured, in milliseconds. */
const step = 50
/** A recording without speech is dropped after this time, in milliseconds. */
const fresh = 20_000
/** What is kept around the speech, in milliseconds. */
const [before, after] = [500, 300]

export interface Hearer {
  /** Whether an answer sounds at the moment, which the microphone may hear. */
  reading: () => boolean
  /** The person has begun to speak. */
  began: () => void
  /** They have finished. The speech is between these seconds of the recording. */
  said: (recording: Blob, from: number, to: number) => void
  /** The microphone is gone, or the browser records nothing. */
  lost: () => void
}

/**
 * Asks for the microphone and keeps it until `release`. It hears only between
 * `listen` and the end of a speech or `rest`. Fails when the browser gives none.
 */
export async function openMicrophone() {
  // Made before the browser asks: it runs only when a press has made it.
  const context = new AudioContext()
  let stream: MediaStream | undefined
  let analyser: AnalyserNode
  try {
    stream = await navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
    })
    analyser = context.createAnalyser()
    context.createMediaStreamSource(stream).connect(analyser)
  } catch (refusal) {
    stream?.getTracks().forEach((track) => track.stop())
    void context.close()
    throw refusal
  }
  const source = stream
  const tracks = source.getTracks()
  const hearing = (on: boolean) => tracks.forEach((track) => (track.enabled = on))
  const samples = new Float32Array(analyser.fftSize)
  const voice = voiceActivity(recordingSeconds * 1000 - before - after)
  let timer: ReturnType<typeof setInterval> | undefined
  let recorder: MediaRecorder | null = null
  let parts: Blob[] = []
  let startedAt = 0
  hearing(false)

  function level(): number {
    analyser.getFloatTimeDomainData(samples)
    return Math.sqrt(samples.reduce((sum, sample) => sum + sample * sample, 0) / samples.length)
  }

  /** Begins a recording and forgets the one before. */
  function record(lost: () => void) {
    const [old, own] = [recorder, [] as Blob[]]
    parts = own
    recorder = new MediaRecorder(source)
    recorder.ondataavailable = (event) => own.push(event.data)
    recorder.onerror = lost
    recorder.start()
    startedAt = performance.now()
    old?.stop()
  }

  function listen(listener: Hearer) {
    rest()
    const lost = () => {
      rest()
      listener.lost()
    }
    tracks.forEach((track) => (track.onended = lost))
    hearing(true)
    try {
      record(lost)
    } catch {
      return lost()
    }
    timer = setInterval(() => {
      const now = performance.now()
      const heard = voice.hear(level(), now, listener.reading())
      if (heard === 'began') listener.began()
      else if (heard) finish(listener, heard.from - before, heard.to + after)
      else if (voice.quiet() && now - startedAt > fresh) record(lost)
    }, step)
  }

  function finish(listener: Hearer, from: number, to: number) {
    const [own, sound] = [recorder!, parts]
    const seconds = (at: number) => Math.max(0, at - startedAt) / 1000
    const [start, end] = [seconds(from), seconds(to)]
    recorder = null
    own.onstop = () => listener.said(new Blob(sound, { type: own.mimeType }), start, end)
    own.stop()
    rest()
  }

  /** Hears nothing until the next `listen`, and drops what was not finished. */
  function rest() {
    clearInterval(timer)
    voice.reset()
    recorder?.stop()
    recorder = null
    hearing(false)
  }

  function release() {
    rest()
    tracks.forEach((track) => {
      track.onended = null
      track.stop()
    })
    void context.close()
  }

  return { listen, rest, release }
}

export type Microphone = Awaited<ReturnType<typeof openMicrophone>>
