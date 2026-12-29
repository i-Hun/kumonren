import { flushPromises } from '@vue/test-utils'
import { describe, expect, it, vi } from 'vitest'
import { useSessionStore } from '~/stores/session'
import { done, json, refused, turn } from '../hubStandIn'
import {
  address,
  browser,
  counts,
  dictate,
  later,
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

const card = { agent: 'team/helper', scope: 'team', name: 'helper', retired: false }
const cards = (may_invoke: boolean) => json({ agents: [{ ...card, may_invoke }] })
const unavailable = 'The agent of this conversation is not available'
const minutes = 60_000

describe('a voice conversation reads', () => {
  it('the answer of the newest turn, when the sound of an older one comes late', async () => {
    const [old, own] = [later(), later()]
    const { hub, press, shows, becomes, begins } = await talk({ speech: [old.reply, own.reply] })
    await press(start)
    await utter()
    await shows('The agent is working.')
    await becomes(done('First.', { turn_id: 't2' }))
    await shows('Preparing the spoken answer')
    await begins(turn())
    await shows('The agent is working.')
    await becomes(done('Second.'))
    await vi.waitFor(() => expect(hub.to('POST', speak)).toHaveLength(2))
    await old.answer(new Response('first'))
    expect(players).toEqual([])
    await shows('Preparing the spoken answer')
    await own.answer(new Response('second'))
    await shows('Reading the answer aloud.')
    expect(players).toHaveLength(1)
  })

  it('the answer to a written message that was there at once', async () => {
    const { hub, chat, press, shows } = await talk({ begins: done('Quick.', { turn_id: 't2' }) })
    await press(start)
    await shows('Listening.')
    await chat.send(address, 'By hand')
    await shows('Reading the answer aloud.')
    expect(hub.to('POST', speak).map(({ body }) => body)).toEqual([{ text: 'Quick.' }])
  })

  it('an answer that came while the person made a sound without words', async () => {
    const late = later()
    const { press, shows, begins } = await talk({ dictation: [late.reply] })
    await press(start)
    await utter()
    await shows('Sending what you said')
    await begins(done('Quick.', { turn_id: 't2' }))
    await late.answer(json({ text: '' })())
    await shows('Reading the answer aloud.')
  })
})

describe('a written agent that is not available', () => {
  it('cannot be talked with', async () => {
    const { button } = await talk({ agent: card.agent, cards: [cards(false)] })
    expect(button(start).attributes('disabled')).toBeDefined()
  })

  it('ends the conversation before a recording is paid', async () => {
    const it = await talk({ agent: card.agent, cards: [cards(true), cards(false)] })
    await it.press(start)
    await it.shows('Listening.')
    it.chat.writtenRevision += 1
    await flushPromises()
    await utter()
    expect(await it.ended()).toContain(unavailable)
    expect(it.hub.to('POST', dictate)).toEqual([])
  })

  it('gets no message when it goes during a dictation, and the words stay', async () => {
    const late = later()
    const it = await talk({
      agent: card.agent,
      cards: [cards(true), cards(false)],
      dictation: [late.reply],
    })
    await it.press(start)
    await utter()
    await vi.waitFor(() => expect(it.hub.to('POST', dictate)).toHaveLength(1))
    it.chat.writtenRevision += 1
    await flushPromises()
    await late.answer(words())
    expect(await it.ended()).toContain(unavailable)
    expect(it.hub.to('POST', say)).toEqual([])
    expect(it.box()).toBe('the weeks')
  })
})

describe('words that are paid but not sent', () => {
  it('stay when the person ends the conversation during the dictation', async () => {
    const late = later()
    const it = await talk({ dictation: [late.reply] })
    await it.page.find('textarea').setValue('Compare')
    await it.press(start)
    await utter()
    await vi.waitFor(() => expect(it.hub.to('POST', dictate)).toHaveLength(1))
    await it.press(stop)
    await late.answer(words())
    expect(it.box()).toBe('Compare the weeks')
    expect(it.hub.to('POST', say)).toEqual([])
  })

  it('stay when the person ends it and the hub then refuses the message', async () => {
    const late = later()
    const it = await talk({ sent: late.reply })
    await it.press(start)
    await utter()
    await vi.waitFor(() => expect(it.hub.to('POST', say)).toHaveLength(1))
    await it.press(stop)
    await late.answer(refused('limit_reached', 409)())
    expect(it.box()).toBe('the weeks')
  })

  it('stay when a message by hand is on its way', async () => {
    const [heard, sent] = [later(), later()]
    const it = await talk({ dictation: [heard.reply], sent: sent.reply })
    await it.press(start)
    await utter()
    await vi.waitFor(() => expect(it.hub.to('POST', dictate)).toHaveLength(1))
    await it.page.find('textarea').setValue('By hand')
    await it.press('Send')
    await heard.answer(words())
    await sent.answer(json({})())
    await vi.waitFor(() => expect(it.box()).toBe('the weeks'))
  })

  it('do not go to the next person', async () => {
    const late = later()
    const it = await talk({ dictation: [late.reply] })
    await it.press(start)
    await utter()
    await vi.waitFor(() => expect(it.hub.to('POST', dictate)).toHaveLength(1))
    useSessionStore().person = { id: 'bob', name: 'Bob' }
    await flushPromises()
    await late.answer(words())
    expect(it.box()).toBe('')
  })
})

describe('a voice conversation without the person', () => {
  const away = 'Nobody touched the page for 10 minutes'

  it('stops listening after ten minutes, counted from the last touch', async () => {
    const it = await talk()
    await it.press(start)
    await sound(0, 9 * minutes)
    document.body.dispatchEvent(new Event('pointerdown', { bubbles: true }))
    await sound(0, 9 * minutes)
    expect(it.status()).toContain('Listening.')
    await sound(0, minutes + 1000)
    expect(await it.ended()).toContain(away)
  })

  it('reads the answer of a long turn, but pays for no more sound around it', async () => {
    const it = await talk()
    await it.press(start)
    await utter()
    await it.shows('The agent is working.')
    await sound(0, 11 * minutes)
    await it.becomes(done('At last.', { turn_id: 't2' }))
    await it.shows('Reading the answer aloud.')
    // A television speaks into the answer, so the page never just listens.
    await utter()
    expect(await it.ended()).toContain(away)
    expect(it.hub.to('POST', dictate)).toHaveLength(1)
  })
})

it('gives the microphone back when the browser cannot measure it', async () => {
  browser(false, true)
  const it = await talk()
  await it.press(start)
  expect(await it.ended()).toContain('The browser gave no microphone.')
  expect(tracks).toHaveLength(1)
  expect(counts.closed).toBe(1)
})

describe('a chat command', () => {
  const path = '/api/v1/sessions/one'

  it.each([
    ['/compact', 'compact', {}],
    ['/retry', 'retry', { sequence: 2, replayed: false }],
  ])('keeps the words that were spoken while %s was on the way', async (typed, route, body) => {
    const [heard, asked] = [later(), later()]
    const it = await talk({
      dictation: [heard.reply],
      routes: { [`POST ${path}/${route}`]: [asked.reply] },
    })
    await it.press(start)
    await utter()
    await it.shows('Sending what you said')
    await it.page.find('textarea').setValue(typed)
    await it.page.find('form').trigger('submit')
    await flushPromises()
    await heard.answer(words())
    expect(it.box()).toBe(`${typed} the weeks`)
    await asked.answer(json(body)())
    await vi.waitFor(() => expect(it.box()).toBe('the weeks'))
  })

  it('that takes the turn back ends the reading of its answer', async () => {
    const it = await talk()
    await it.press(start)
    await utter()
    await it.shows('The agent is working.')
    await it.becomes(done('Answer.', { turn_id: 't2' }))
    await it.shows('Reading the answer aloud.')
    await it.undo()
    await it.shows('Listening.')
    expect(players[0]!.paused).toBe(true)
  })
})
