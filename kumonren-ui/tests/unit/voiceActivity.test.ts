import { describe, expect, it } from 'vitest'
import { voiceActivity } from '../../app/utils/voiceActivity'

/** Plays levels, each for a time in milliseconds, and says what was noticed and when. */
function play(sounds: [level: number, ms: number][], reading = false, longest = 60_000) {
  const voice = voiceActivity(longest)
  const noticed: unknown[] = []
  let at = 0
  for (const [level, ms] of sounds) {
    for (const end = at + ms; at < end; at += 50) {
      const heard = voice.hear(level, at, reading)
      if (heard) noticed.push(heard === 'began' ? `began ${at}` : heard)
    }
  }
  return noticed
}

describe('when a person speaks', () => {
  it('tells the beginning, bridges a short gap and ends after a pause', () => {
    const noticed = play([
      [0.001, 1000],
      [0.1, 1000],
      [0.001, 1000],
      [0.1, 500],
      [0.001, 2000],
    ])
    expect(noticed).toEqual(['began 1200', { from: 1000, to: 3450 }])
  })

  it('takes neither silence nor a knock for speech', () => {
    expect(play([[0, 60_000]])).toEqual([])
    const knocks: [number, number][] = [
      [0.001, 1000],
      [0.5, 100],
      [0.001, 1000],
      [0.5, 100],
      [0.001, 3000],
    ]
    expect(play(knocks)).toEqual([])
  })

  it('takes a steady noise for the room, and speech over it for speech', () => {
    expect(play([[0.05, 60_000]])).toEqual([])
    const over = play([
      [0.05, 1000],
      [0.3, 500],
      [0.05, 2000],
    ])
    expect(over).toEqual(['began 1200', { from: 1000, to: 1450 }])
  })

  it('is not misled by a microphone that wakes up', () => {
    const waking: [number, number][] = [
      [0, 100],
      [0.05, 60_000],
    ]
    expect(play(waking)).toEqual([])
    const voice = voiceActivity(60_000)
    for (let at = 0; at < 1000; at += 50) voice.hear(0.05, at, false)
    voice.reset()
    const again = Array.from({ length: 40 }, (_, i) =>
      voice.hear(i < 2 ? 0 : 0.05, 2000 + i * 50, false),
    )
    expect(again.filter(Boolean)).toEqual([])
  })

  it('ends a speech at a noise that began with it and stays', () => {
    const noticed = play([
      [0.001, 1000],
      [0.05, 10_000],
    ])
    expect(noticed).toHaveLength(2)
  })

  it('wants more while an answer sounds', () => {
    const echo: [number, number][] = [
      [0.001, 1000],
      [0.025, 500],
      [0.001, 2000],
    ]
    expect(play(echo)).toHaveLength(2)
    expect(play(echo, true)).toEqual([])
  })

  it('ends a speech without a pause at the longest recording', () => {
    const noticed = play(
      [
        [0.001, 1000],
        [0.1, 2000],
      ],
      false,
      1000,
    )
    expect(noticed[1]).toEqual({ from: 1000, to: 2000 })
  })
})
