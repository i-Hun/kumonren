import { flushPromises } from '@vue/test-utils'
import { describe, expect, it, vi } from 'vitest'
import { useSessionStore } from '~/stores/session'
import { done } from '../hubStandIn'
import {
  address,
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
import { BrowserRecognition, hide, holdMicrophone, wakeDevices } from '../wakeStandIn'

voiceTests()
const { recognizers, LocalRecognition } = wakeDevices()

const arm = 'Listen locally for “Hello Kumonren”'
const disarm = 'Stop wake phrase listening'
const off = 'Microphone off.'
const starting = 'Starting local wake phrase listening…'
const listening = 'Listening locally for “Hello Kumonren”.'
const handoff = 'Wake phrase heard. Switching microphones…'
const dictation = 'Dictate'

type Box = Awaited<ReturnType<typeof talk>>

async function optedIn(box: Box) {
  await box.press(arm)
  expect(recognizers).toHaveLength(1)
  const device = recognizers[0]!
  expect(device.start).toHaveBeenCalledOnce()
  return device
}

function noUpstream({ hub }: Box) {
  for (const path of [dictate, say, speak]) expect(hub.to('POST', path)).toEqual([])
}

it('is off until opted in, listens locally, and only sends fresh speech after the handoff', async () => {
  const box = await talk({ begins: done('Quick.', { turn_id: 't2' }) })
  const mic = vi.spyOn(navigator.mediaDevices, 'getUserMedia')
  expect(box.status()).toContain(off)
  expect(recognizers).toEqual([])
  expect(mic).not.toHaveBeenCalled()
  noUpstream(box)

  const device = await optedIn(box)
  expect(device.lang).toBe('en-US')
  device.status('start')
  await flushPromises()
  expect(box.status()).toContain(starting)
  device.status('audiostart')
  await box.shows(listening)
  expect(box.button(disarm).isVisible()).toBe(true)
  expect(box.button(start).attributes('disabled')).toBeDefined()
  expect(box.button(dictation).attributes('disabled')).toBeDefined()

  device.words('Hello Kumonren', false)
  for (const near of [
    'Hello',
    'Kumonren',
    'Hello Kumonrens',
    'Well, hello Kumonren',
    'Other speech',
  ]) {
    device.words(near)
  }
  await flushPromises()
  expect(box.status()).toContain(listening)
  expect(mic).not.toHaveBeenCalled()
  expect(counts.recorders).toBe(0)
  noUpstream(box)

  device.words('  HELLO   Kumonren. ')
  device.words()
  await box.shows(handoff)
  expect(device.abort).toHaveBeenCalledOnce()
  device.error('aborted')
  expect(mic).not.toHaveBeenCalled()
  noUpstream(box)
  device.end()
  await box.shows('Listening. Speak, then pause.')
  expect(mic).toHaveBeenCalledOnce()
  expect(counts.recorders).toBe(1)
  device.words()
  noUpstream(box)
  await utter()
  await box.shows('Reading the answer aloud.')
  expect(box.hub.to('POST', dictate)).toHaveLength(1)
  expect(box.hub.to('POST', say).map(({ body }) => body)).toEqual([{ text: 'the weeks' }])
  expect(box.hub.to('POST', speak).map(({ body }) => body)).toEqual([{ text: 'Quick.' }])

  await box.press(stop)
  expect(tracks[0]!.stop).toHaveBeenCalledOnce()
  device.words()
  device.end()
  expect(box.status()).toContain(off)
  expect(box.button(arm).isVisible()).toBe(true)
  expect(mic).toHaveBeenCalledOnce()
  expect(recognizers).toHaveLength(1)
})

it('uses the displayed Russian phrase and installed-language selection', async () => {
  const i18n = useNuxtApp().$i18n
  await i18n.setLocale('ru')
  try {
    const box = await talk()
    await box.press('Слушать на устройстве фразу «Привет Кумонрен»')
    const device = recognizers[0]!
    expect(device.lang).toBe('ru-RU')
    device.status('audiostart')
    await box.shows('Слушаю на устройстве фразу «Привет Кумонрен».')
    device.words()
    await flushPromises()
    expect(tracks).toEqual([])
    device.words('Привет, КУМОНРЕН!')
    device.end()
    await box.shows('Слушаю. Говорите, затем сделайте паузу.')
  } finally {
    await i18n.setLocale('en')
  }
})

it.each(['before audio starts', 'while listening', 'after a match'])(
  'stops %s without handing off',
  async (when) => {
    const box = await talk()
    const device = await optedIn(box)
    if (when !== 'before audio starts') device.status('audiostart')
    if (when === 'after a match') device.words()
    await flushPromises()
    await box.press(disarm)
    expect(device.abort).toHaveBeenCalledOnce()
    expect(box.button(start).attributes('disabled')).toBeDefined()
    device.status('audiostart')
    device.words()
    device.end()
    await box.shows(off)
    expect(tracks).toEqual([])
    noUpstream(box)
    await box.press(start)
    await box.shows('Listening. Speak, then pause.')
    expect(tracks).toHaveLength(1)
  },
)

it('shows resumed capture, then stays off after the service ends on its own', async () => {
  const box = await talk()
  const device = await optedIn(box)
  device.status('audiostart')
  await box.shows(listening)
  device.status('audioend')
  await box.shows('Microphone off. Checking for the wake phrase on this device…')
  device.status('audiostart')
  await box.shows(listening)
  device.end()
  await box.shows('Local listening ended. The microphone is off.')
  expect(box.button(arm).isVisible()).toBe(true)
  device.words()
  expect(recognizers).toHaveLength(1)
  expect(tracks).toEqual([])
  noUpstream(box)
})

it.each([
  ['not-allowed', 'The browser did not allow local microphone access.'],
  ['language-not-supported', 'The on-device language pack for this phrase is not available.'],
])('reports %s without blocking manual start', async (error, note) => {
  const box = await talk()
  const device = await optedIn(box)
  device.status('start')
  device.error(error)
  await flushPromises()
  expect(box.page.get('[role=alert]').text()).toContain(note)
  expect(box.button(start).attributes('disabled')).toBeDefined()
  device.end()
  await flushPromises()
  expect(tracks).toEqual([])
  noUpstream(box)
  await box.press(start)
  await box.shows('Listening. Speak, then pause.')
})

it('ignores late speech after a no-speech timeout and waits for the service to end', async () => {
  const box = await talk()
  const device = await optedIn(box)
  device.status('audiostart')
  device.error('no-speech')
  device.words()
  await flushPromises()
  expect(box.button(start).attributes('disabled')).toBeDefined()
  device.end()
  await box.shows('Local listening ended. The microphone is off.')
  expect(tracks).toEqual([])
  noUpstream(box)
})

it('does not hand off if the recognizer fails while shutting down after a match', async () => {
  const box = await talk()
  const device = await optedIn(box)
  device.capturesWakePhrase()
  await box.shows(handoff)
  device.error('audio-capture')
  await flushPromises()
  expect(box.button(start).attributes('disabled')).toBeDefined()
  device.end()
  await flushPromises()
  expect(box.page.get('[role=alert]').text()).toContain(
    'The browser could not listen for the wake phrase',
  )
  expect(tracks).toEqual([])
  noUpstream(box)
})

it.each(['missing', 'remote-only', 'ignores local mode'])(
  'never starts a browser recognizer that is %s',
  async (mode) => {
    const browserStart = vi.fn()
    class Remote extends BrowserRecognition {
      override start = browserStart
    }
    class IgnoresLocal extends Remote {
      get processLocally() {
        return false
      }
      set processLocally(_: boolean) {
        /* A browser may refuse the setting. */
      }
    }
    vi.stubGlobal(
      'SpeechRecognition',
      mode === 'missing' ? undefined : mode === 'remote-only' ? Remote : IgnoresLocal,
    )
    const box = await talk()
    await box.press(arm)
    expect(box.page.get('[role=alert]').text()).toContain(
      'This browser does not support on-device wake phrase listening.',
    )
    expect(browserStart).not.toHaveBeenCalled()
    expect(tracks).toEqual([])
    noUpstream(box)
    await box.press(start)
    await box.shows('Listening. Speak, then pause.')
  },
)

it('allows the prefixed browser API only when it can run on the device', async () => {
  vi.stubGlobal('SpeechRecognition', BrowserRecognition)
  vi.stubGlobal('webkitSpeechRecognition', LocalRecognition)
  const box = await talk()
  const device = await optedIn(box)
  device.status('audiostart')
  await box.shows(listening)
})

it('cannot arm over dictation or manual microphone startup', async () => {
  const box = await talk()
  await box.press(dictation)
  expect(box.button(arm).attributes('disabled')).toBeDefined()
  expect(recognizers).toEqual([])
  await box.press('Stop recording')
  await vi.waitFor(() => expect(box.button(start).attributes('disabled')).toBeUndefined())
  const mic = holdMicrophone()
  await box.press(start)
  expect(box.button(arm).exists() && box.button(arm).attributes('disabled') === undefined).toBe(
    false,
  )
  mic.allow()
  await box.shows('Listening. Speak, then pause.')
  expect(recognizers).toEqual([])
})

const boundaries: [string, (box: Box) => unknown][] = [
  ['conversation change', (box) => box.page.setProps({ address: { ...address, name: 'two' } })],
  ['route navigation', () => useRouter().push({ query: { wake: 'other' } })],
  ['hidden tab', hide],
  [
    'account change',
    () => {
      useSessionStore().person = { id: 'bob', name: 'Bob' }
    },
  ],
  [
    'voice disabled',
    () => {
      useSessionStore().speech = false
    },
  ],
  ['unmount', leave],
]

describe.each(boundaries)('%s cancels consent', (_, cross) => {
  it('before browser audio starts, even if stale speech arrives', async () => {
    const box = await talk()
    const device = await optedIn(box)
    await cross(box)
    expect(device.abort).toHaveBeenCalledOnce()
    device.status('audiostart')
    device.words()
    device.end()
    await flushPromises()
    expect(tracks).toEqual([])
    noUpstream(box)
  })

  it('while the match is waiting for local capture to end', async () => {
    const box = await talk()
    const device = await optedIn(box)
    device.capturesWakePhrase()
    await box.shows(handoff)
    await cross(box)
    device.end()
    await flushPromises()
    expect(tracks).toEqual([])
    noUpstream(box)
  })

  it('while the conversation microphone request is pending', async () => {
    const box = await talk()
    const mic = holdMicrophone()
    const device = await optedIn(box)
    device.status('audiostart')
    device.words()
    device.end()
    await box.shows('Asking the browser for the microphone…')
    await cross(box)
    mic.allow()
    await vi.waitFor(() => expect(tracks[0]?.stop).toHaveBeenCalledOnce())
    expect(counts.recorders).toBe(0)
    noUpstream(box)
  })
})

it('does not share consent or overlap local capture with a newly mounted composer', async () => {
  const old = await talk()
  const device = await optedIn(old)
  device.status('audiostart')
  await old.shows(listening)
  leave()

  const next = await talk()
  expect(next.button(start).attributes('disabled')).toBeDefined()
  expect(next.button(dictation).attributes('disabled')).toBeDefined()
  expect(next.button(arm).attributes('disabled')).toBeDefined()
  device.words()
  device.end()
  await flushPromises()
  expect(next.status()).toContain(off)
  expect(tracks).toEqual([])
  await next.press(arm)
  expect(recognizers).toHaveLength(2)
  const fresh = recognizers[1]!
  fresh.status('audiostart')
  await next.shows(listening)
  device.words()
  device.end()
  expect(fresh.abort).not.toHaveBeenCalled()
  noUpstream(next)
})

it('stops a pending conversation microphone and prevents another capture until it is returned', async () => {
  const box = await talk()
  const mic = holdMicrophone()
  const device = await optedIn(box)
  device.capturesWakePhrase()
  device.end()
  await box.shows('Asking the browser for the microphone…')
  await box.press(stop)
  expect(box.button(start).attributes('disabled')).toBeDefined()
  expect(box.button(arm).attributes('disabled')).toBeDefined()
  expect(box.button(dictation).attributes('disabled')).toBeDefined()
  mic.allow()
  await vi.waitFor(() => expect(tracks[0]?.stop).toHaveBeenCalledOnce())
  expect(counts.recorders).toBe(0)
  await box.press(start)
  await box.shows('Listening. Speak, then pause.')
  expect(mic.request).toHaveBeenCalledTimes(2)
  expect(counts.recorders).toBe(1)
  noUpstream(box)
})

it('releases an activated conversation microphone when the tab is hidden', async () => {
  const box = await talk()
  const device = await optedIn(box)
  device.capturesWakePhrase()
  device.end()
  await box.shows('Listening. Speak, then pause.')
  hide()
  expect(tracks[0]!.stop).toHaveBeenCalledOnce()
  await utter()
  noUpstream(box)
})
