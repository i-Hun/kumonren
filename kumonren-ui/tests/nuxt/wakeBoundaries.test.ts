import { flushPromises } from '@vue/test-utils'
import { expect, it, vi } from 'vitest'
import {
  counts,
  dictate,
  leave,
  say,
  speak,
  start,
  stop,
  talk,
  tracks,
  utter,
  voiceTests,
} from '../voiceStandIn'
import { hide, holdMicrophone, wakeDevices } from '../wakeStandIn'

voiceTests()
const { LocalRecognition, recognizers } = wakeDevices()
const arm = 'Listen locally for “Hello Kumonren”'
const stopWake = 'Stop wake phrase listening'
const dictation = 'Dictate'

const boundaries = [
  ['Stop', async (box: Awaited<ReturnType<typeof talk>>) => box.press(stopWake)],
  ['a hidden tab', hide],
  ['unmount', leave],
] as const

it.each(boundaries)(
  '%s cancels a pending on-device availability check before native start',
  async (_, cancel) => {
    const { promise, resolve } = Promise.withResolvers<string>()
    const preflight = vi.spyOn(LocalRecognition, 'available').mockReturnValueOnce(promise)
    const box = await talk()
    await box.press(arm)
    await cancel(box)
    resolve('available')
    await flushPromises()
    expect(preflight).toHaveBeenCalledExactlyOnceWith({ langs: ['en-US'], processLocally: true })
    for (const device of recognizers) expect(device.start).not.toHaveBeenCalled()
    expect(tracks).toEqual([])
  },
)

it('does not reuse a cancelled preflight for a new opt-in', async () => {
  const old = Promise.withResolvers<string>()
  const fresh = Promise.withResolvers<string>()
  vi.spyOn(LocalRecognition, 'available')
    .mockReturnValueOnce(old.promise)
    .mockReturnValueOnce(fresh.promise)
  const box = await talk()
  await box.press(arm)
  await box.press(stopWake)
  await box.press(arm)
  old.resolve('available')
  await flushPromises()
  for (const device of recognizers) expect(device.start).not.toHaveBeenCalled()

  fresh.resolve('available')
  await flushPromises()
  const started = recognizers.filter((device) => device.start.mock.calls.length > 0)
  expect(started).toEqual([recognizers.at(-1)])
  started[0]!.status('audiostart')
  await box.shows('Listening locally for “Hello Kumonren”.')
})

it('never starts a recognizer with local mode but no availability preflight', async () => {
  const startNative = vi.fn()
  const devices = new Set<EventTarget>()
  class NoPreflight extends EventTarget {
    processLocally = false
    start = startNative
    abort = vi.fn()

    constructor() {
      super()
      devices.add(this)
    }
  }
  vi.stubGlobal('SpeechRecognition', NoPreflight)
  const box = await talk()
  try {
    await box.press(arm)
    expect(startNative).not.toHaveBeenCalled()
    expect(box.page.get('[role=alert]').text()).toContain('does not support on-device')
    await box.press(start)
    await box.shows('Listening. Speak, then pause.')
  } finally {
    for (const device of devices) device.dispatchEvent(new Event('end'))
  }
})

it.each(['downloadable', 'downloading', 'unavailable'])(
  'never starts or installs a language pack that is %s',
  async (status) => {
    const install = vi.fn()
    class LanguagePack extends LocalRecognition {
      static override available = async () => status
      static install = install
    }
    vi.stubGlobal('SpeechRecognition', LanguagePack)
    const box = await talk()
    await box.press(arm)
    expect(box.page.get('[role=alert]').text()).toContain('language pack')
    for (const device of recognizers) expect(device.start).not.toHaveBeenCalled()
    expect(install).not.toHaveBeenCalled()
    await box.press(start)
    await box.shows('Listening. Speak, then pause.')
  },
)

it.each(boundaries)(
  '%s retires a native start that outlives the first abort',
  async (_, cancel) => {
    let started = false
    let capturing = false
    class NativeDelay extends LocalRecognition {
      override abort = vi.fn(() => {
        if (started) capturing = false
      })
    }
    vi.stubGlobal('SpeechRecognition', NativeDelay)
    const box = await talk()
    await box.press(arm)
    const device = recognizers[0]!
    expect(device.start).toHaveBeenCalledOnce()
    await cancel(box)
    expect(device.abort).toHaveBeenCalledOnce()
    expect(capturing).toBe(false)
    try {
      // Chromium can still start the service after abort() found no active service.
      started = true
      capturing = true
      device.status('start')
      expect(capturing).toBe(false)
      // Audio may have started by the time the browser processes the abort.
      capturing = true
      device.status('audiostart')
      expect(capturing).toBe(false)
      device.words()
      await flushPromises()
      expect(tracks).toEqual([])
      for (const path of [dictate, say, speak]) expect(box.hub.to('POST', path)).toEqual([])
    } finally {
      device.end()
    }
  },
)

it.each([false, true])(
  'releases a pre-service language error without end (stopped: %s)',
  async (stopped) => {
    const box = await talk()
    await box.press(arm)
    const device = recognizers[0]!
    if (stopped) await box.press(stopWake)
    device.error('language-not-supported')
    await flushPromises()
    if (!stopped) expect(box.page.get('[role=alert]').text()).toContain('language pack')
    expect(tracks).toEqual([])
    expect(box.button(start).attributes('disabled')).toBeUndefined()
    await box.press(start)
    await box.shows('Listening. Speak, then pause.')
  },
)

it('keeps a started service locked until end even if it reports a language error', async () => {
  const box = await talk()
  await box.press(arm)
  const device = recognizers[0]!
  device.status('start')
  device.error('language-not-supported')
  await flushPromises()
  expect(box.button(start).attributes('disabled')).toBeDefined()
  expect(box.page.get('[role=alert]').text()).toContain('language pack')
  device.end()
  await flushPromises()
  await box.press(dictation)
  expect(box.button('Stop recording').exists()).toBe(true)
  await box.press('Stop recording')
  await vi.waitFor(() => expect(box.hub.to('POST', dictate)).toHaveLength(1))
})

it('discards late draft dictation before a new composer can wake and send fresh speech', async () => {
  const old = await talk()
  await old.page.setProps({ draft: 'new' })
  const mic = holdMicrophone()
  await old.press(dictation)
  expect(mic.request).toHaveBeenCalledOnce()
  leave()
  const next = await talk()
  await next.press(arm)
  const localStarts = recognizers.flatMap((device) => device.start.mock.calls)
  const disabled = [arm, start, dictation].every((name) => {
    const button = next.button(name)
    return button.exists() && button.attributes('disabled') !== undefined
  })
  mic.allow()
  await vi.waitFor(() => expect(tracks[0]?.stop).toHaveBeenCalledOnce())
  expect(localStarts).toEqual([])
  expect(disabled).toBe(true)
  expect(counts.recorders).toBe(0)
  expect(old.hub.to('POST', dictate)).toEqual([])

  await next.press(arm)
  const device = recognizers[0]!
  device.capturesWakePhrase()
  await next.shows('Wake phrase heard. Switching microphones…')
  expect(mic.request).toHaveBeenCalledOnce()
  device.end()
  await next.shows('Listening. Speak, then pause.')
  for (const path of [dictate, say, speak]) expect(next.hub.to('POST', path)).toEqual([])
  await utter()
  await next.shows('The agent is working.')
  expect(next.hub.to('POST', dictate)).toHaveLength(1)
  await next.press(stop)
  expect(tracks[1]?.stop).toHaveBeenCalledOnce()
})

it('keeps another composer from dictating while manual voice owns the microphone', async () => {
  const old = await talk()
  await old.press(start)
  await old.shows('Listening. Speak, then pause.')
  try {
    const next = await talk()
    await next.press(dictation)
    expect(tracks).toHaveLength(1)
    await old.press(stop)
    await flushPromises()
    await next.press(dictation)
    expect(next.button('Stop recording').exists()).toBe(true)
    await next.press('Stop recording')
    await vi.waitFor(() => expect(next.hub.to('POST', dictate)).toHaveLength(1))
  } finally {
    old.page.unmount()
  }
})
