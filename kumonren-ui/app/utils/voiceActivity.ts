/** The level of a sound that may be speech in a quiet room. */
const quietest = 0.015
/** Speech is this many times louder than what the room always has. */
const overRoom = 3
/** While an answer sounds, the microphone may hear a rest of it. */
const overReading = 2
/** A knock is shorter than this, in milliseconds. */
const word = 200
const wordOverReading = 300
/** A silence of this length ends what the person says. */
const pause = 1500
/** How many levels tell what the room always has. */
const remembered = 60
/** A microphone that was just switched on gives almost nothing for so many levels. */
const waking = 4

export interface Spoken {
  /** When it began and ended, by the clock of `hear`. */
  from: number
  to: number
}

/**
 * Tells from the levels of a microphone when a person begins to speak and when
 * they have finished. `longest` ends a speech that has no pause.
 */
export function voiceActivity(longest: number) {
  // Speech has gaps, so the lowest of the last levels is the room itself.
  let levels: number[] = []
  let first: number | null = null
  let last = 0
  let speaking = false
  let skipped = 0

  /** `reading`: an answer sounds at the moment. `at` is in milliseconds. */
  function hear(level: number, at: number, reading: boolean): 'began' | Spoken | null {
    if (skipped < waking) {
      skipped += 1
      return null
    }
    levels = [...levels.slice(1 - remembered), level]
    const room = Math.max(quietest, Math.min(...levels) * overRoom)
    if (level > (reading ? room * overReading : room)) {
      first ??= at
      last = at
      if (!speaking && at - first >= (reading ? wordOverReading : word)) {
        speaking = true
        return 'began'
      }
    } else if (!speaking && at - last > word) first = null
    if (speaking && first !== null && (at - last >= pause || at - first >= longest)) {
      const spoken = { from: first, to: last }
      reset()
      return spoken
    }
    return null
  }

  /** Before the microphone is switched on again. */
  function reset() {
    skipped = 0
    first = null
    speaking = false
  }

  /** Nothing was loud lately. */
  const quiet = () => first === null

  return { hear, reset, quiet }
}
