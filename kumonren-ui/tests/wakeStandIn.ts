import { afterEach, beforeEach, expect, vi } from 'vitest'

export class BrowserRecognition extends EventTarget {
  static available = async (_options: { langs: string[]; processLocally: boolean }) => 'available'

  lang = ''
  start = vi.fn()
  abort = vi.fn()

  status(type: string) {
    this.dispatchEvent(new Event(type))
  }

  error(error: string) {
    this.dispatchEvent(Object.assign(new Event('error'), { error }))
  }

  words(transcript = 'Hello Kumonren', isFinal = true) {
    const results = [Object.assign([{ transcript }], { isFinal })]
    this.dispatchEvent(Object.assign(new Event('result'), { resultIndex: 0, results }))
  }

  capturesWakePhrase() {
    this.status('audiostart')
    this.words()
  }

  end() {
    this.status('audioend')
    this.status('end')
  }
}

export function wakeDevices() {
  const recognizers: BrowserRecognition[] = []
  class LocalRecognition extends BrowserRecognition {
    processLocally = false

    constructor() {
      super()
      recognizers.push(this)
      this.start.mockImplementation(() => expect(this.processLocally).toBe(true))
    }
  }

  beforeEach(() => {
    recognizers.length = 0
    vi.stubGlobal('SpeechRecognition', LocalRecognition)
    vi.stubGlobal('webkitSpeechRecognition', undefined)
  })
  afterEach(() => {
    for (const device of recognizers) device.end()
  })

  return { recognizers, LocalRecognition }
}

export function holdMicrophone() {
  const devices = navigator.mediaDevices
  const open = devices.getUserMedia.bind(devices)
  const { promise, resolve } = Promise.withResolvers<undefined>()
  const request = vi.spyOn(devices, 'getUserMedia').mockImplementationOnce(async (options) => {
    await promise
    return open(options)
  })
  return { request, allow: () => resolve(undefined) }
}

export function hide() {
  vi.spyOn(document, 'hidden', 'get').mockReturnValue(true)
  document.dispatchEvent(new Event('visibilitychange'))
}
