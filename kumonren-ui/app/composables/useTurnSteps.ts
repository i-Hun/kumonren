import type { Step, Turn } from '~/types/chat'
import { readSteps } from '~/utils/conversationReads'
import type { Failure } from '~/utils/outcome'
import { isLive } from '~/utils/turnState'

/**
 * The steps of the live turn and of those that the person opened. A long turn has
 * thousands, so after the first look only what is new or changed is read.
 */
export function useTurnSteps() {
  const steps = shallowRef<Record<string, Step[]>>({})
  /** By turn the cursor after what is in `steps`, and whether the turn had ended before. */
  const wanted = new Map<string, { after?: string; complete: boolean }>()

  function forget() {
    wanted.clear()
    steps.value = {}
  }

  /** False if the steps of this turn are followed already. */
  function want(turnId: string): boolean {
    if (wanted.has(turnId)) return false
    wanted.set(turnId, { complete: false })
    return true
  }

  /** Reads on in the turns as the conversation has just told them. */
  async function follow(
    turns: Turn[],
    unattended: boolean,
    isCurrent: () => boolean,
  ): Promise<Failure | undefined> {
    for (const turn of turns) {
      if (isLive(turn)) want(turn.turn_id)
      const reader = wanted.get(turn.turn_id)
      if (!reader || reader.complete) continue
      let more = true
      while (more) {
        const read = await readSteps(useHub(), turn.turn_id, reader.after, unattended)
        if (!isCurrent()) return
        if (!read.ok) return read
        const list = [...(steps.value[turn.turn_id] ?? [])]
        for (const step of read.data.steps) list[step.number - 1] = step
        steps.value = { ...steps.value, [turn.turn_id]: list }
        reader.after = read.data.next
        more = read.data.more
      }
      reader.complete = !isLive(turn)
    }
  }

  return { steps, forget, want, follow }
}
