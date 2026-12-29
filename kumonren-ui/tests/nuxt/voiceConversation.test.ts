import { flushPromises } from '@vue/test-utils'
import { describe, expect, it, vi } from 'vitest'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import type { Turn } from '~/types/chat'
import { done, json, refused, turn } from '../hubStandIn'
import {
  address,
  browser,
  counts,
  cuts,
  dictate,
  later,
  leave,
  players,
  say,
  sound,
  speak,
  start,
  stop,
  talk,
  tracks,
  utter,
  voiceTests,
  words,
} from '../voiceStandIn'

voiceTests()

describe('a voice conversation', () => {
  it('is offered only where the hub both hears and speaks', async () => {
    const { button } = await talk()
    const session = useSessionStore()
    expect(button(start).exists()).toBe(true)
    session.speech = false
    await flushPromises()
    expect(button(start).exists()).toBe(false)
    ;[session.speech, session.dictation] = [true, false]
    await flushPromises()
    expect(button(start).exists()).toBe(false)
  })

  it('sends what was said, reads the answer aloud and listens again', async () => {
    const { hub, press, shows, becomes, button } = await talk()
    await press(start)
    await shows('Listening.')
    await utter()
    await shows('The agent is working.')
    expect(hub.to('POST', dictate)[0]!.headers.get('x-form-key')).toBe('key')
    expect(hub.to('POST', say).map(({ body }) => body)).toEqual([{ text: 'the weeks' }])
    // Only the speech and a little around it is paid.
    expect(cuts).toHaveLength(1)
    expect(cuts[0]!.from).toBeCloseTo(0, 0)
    expect(cuts[0]!.seconds).toBeCloseTo(1.8, 0)
    expect(tracks[0]!.enabled).toBe(false)
    expect(hub.to('POST', speak)).toEqual([])

    await becomes(done('Ten orders.', { turn_id: 't2' }))
    await shows('Reading the answer aloud.')
    expect(hub.to('POST', speak).map(({ body }) => body)).toEqual([{ text: 'Ten orders.' }])
    expect(players[0]).toMatchObject({ src: 'blob:sound', paused: false })
    players[0]!.onended!()
    await shows('Listening.')
    expect(URL.revokeObjectURL).toHaveBeenCalledWith('blob:sound')

    await utter()
    await vi.waitFor(() => expect(hub.to('POST', say)).toHaveLength(2))
    await press(stop)
    expect(tracks[0]!.stop).toHaveBeenCalled()
    expect(button(start).exists()).toBe(true)
  })

  it('reads an answer that was there as soon as the message was', async () => {
    const { press, shows } = await talk({ begins: done('Quick.', { turn_id: 't2' }) })
    await press(start)
    await utter()
    await shows('Reading the answer aloud.')
  })

  it('sends no silence, however long, and keeps no long recording of it', async () => {
    const { hub, press, shows } = await talk()
    await press(start)
    await sound(0, 300_000)
    expect(counts.recorders).toBeGreaterThan(10)
    expect(hub.to('POST', dictate)).toEqual([])
    await sound(0.2, 1000)
    await sound(0, 2000)
    await shows('The agent is working.')
    expect(cuts[0]!.seconds).toBeLessThan(2)
  })

  it('stops the reading when the person speaks, and takes their words', async () => {
    const { hub, press, shows, becomes, status } = await talk()
    await press(start)
    await utter()
    await shows('The agent is working.')
    await becomes(done('A long answer.', { turn_id: 't2' }))
    await shows('Reading the answer aloud.')
    await sound(0.2, 500)
    expect(players[0]!.paused).toBe(true)
    expect(status()).toContain('You are speaking.')
    await sound(0, 2000)
    await vi.waitFor(() => expect(hub.to('POST', say)).toHaveLength(2))
  })

  it('leaves an approval to the person and goes on after it', async () => {
    const { hub, press, shows, becomes } = await talk()
    await press(start)
    await utter()
    await shows('The agent is working.')
    const approval = { call_id: 'c1' } as unknown as Extract<Turn, { state: 'waiting' }>['approval']
    await becomes(turn({ turn_id: 't2', state: 'waiting', approval }))
    await shows('The agent waits for you')
    // What is said now goes nowhere.
    await utter()
    expect(hub.to('POST', dictate)).toHaveLength(1)
    expect(hub.to('POST', speak)).toEqual([])
    await becomes(done('Sent.', { turn_id: 't2' }))
    await shows('Reading the answer aloud.')
  })

  it('waits for a turn that goes on at the start, and for one that is written', async () => {
    const { hub, chat, press, shows, becomes } = await talk({}, turn())
    await press(start)
    await shows('The agent is working.')
    await becomes(done('Done now.'))
    await shows('Reading the answer aloud.')
    players[0]!.onended!()
    await shows('Listening.')
    await chat.send(address, 'By hand')
    await shows('The agent is working.')
    await utter()
    expect(hub.to('POST', dictate)).toEqual([])
  })

  it('listens again after a turn that the person has stopped', async () => {
    const { press, shows, becomes } = await talk()
    await press(start)
    await utter()
    await shows('The agent is working.')
    await becomes(turn({ turn_id: 't2', state: 'stopped' }))
    await shows('Listening.')
    expect(players).toEqual([])
  })
})

describe('a voice conversation ends', () => {
  it('when the browser gives no microphone', async () => {
    browser(true)
    const it = await talk()
    await it.press(start)
    expect(await it.ended()).toContain('The browser gave no microphone.')
  })

  it('when the microphone goes away', async () => {
    const it = await talk()
    await it.press(start)
    tracks[0]!.onended!()
    expect(await it.ended()).toContain('The browser gave no microphone.')
  })

  it('at the spending limit of a recording, and sends nothing', async () => {
    const it = await talk({ dictation: [refused('limit_reached', 409)] })
    await it.press(start)
    await utter()
    expect(await it.ended()).toContain('The spending limit is used up.')
    expect(it.hub.to('POST', say)).toEqual([])
  })

  it('at the spending limit of a spoken answer', async () => {
    const it = await talk({ speech: [refused('limit_reached', 409)] })
    await it.press(start)
    await utter()
    await it.shows('The agent is working.')
    await it.becomes(done('Ten.', { turn_id: 't2' }))
    expect(await it.ended()).toContain('The spending limit is used up.')
  })

  it('when the message is refused, and keeps the words in the box', async () => {
    const it = await talk({ sent: refused('limit_reached', 409) })
    await it.press(start)
    await utter()
    expect(await it.ended()).toContain('Your words are in the message box.')
    expect(it.page.find('textarea').element.value).toBe('the weeks')
  })

  it('when the turn fails', async () => {
    const it = await talk()
    await it.press(start)
    await utter()
    await it.shows('The agent is working.')
    await it.becomes(turn({ turn_id: 't2', state: 'failed', code: 'model_unavailable' }))
    expect(await it.ended()).toContain('The voice conversation has ended')
  })

  it('after three recordings without words', async () => {
    const it = await talk({ dictation: [json({ text: ' ' })] })
    await it.press(start)
    for (const count of [1, 2, 3]) {
      await utter()
      await vi.waitFor(() => expect(it.hub.to('POST', dictate)).toHaveLength(count))
      if (count < 3) await it.shows('Listening.')
    }
    expect(await it.ended()).toContain('without words')
    expect(it.hub.to('POST', say)).toEqual([])
  })

  it('when the browser cannot play', async () => {
    const it = await talk()
    await it.press(start)
    await utter()
    await it.shows('The agent is working.')
    await it.becomes(done('Ten.', { turn_id: 't2' }))
    await it.shows('Reading the answer aloud.')
    players[0]!.onerror!()
    expect(await it.ended()).toContain('could not play')
  })

  it('with the page, and what was asked for is dropped', async () => {
    const late = later()
    const it = await talk({ dictation: [late.reply] })
    await it.press(start)
    await utter()
    await vi.waitFor(() => expect(it.hub.to('POST', dictate)).toHaveLength(1))
    leave()
    expect(tracks[0]!.stop).toHaveBeenCalled()
    await late.answer(words())
    expect(it.hub.to('POST', say)).toEqual([])
    // They were paid.
    expect(useChatStore().drafts['/c/one']).toBe('the weeks')
  })
})
