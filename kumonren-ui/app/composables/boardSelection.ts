import type { InjectionKey } from 'vue'

const selectionKey: InjectionKey<BoardSelection> = Symbol('boardSelection')

type Reason = () => string
export type BoardSelection = ReturnType<typeof selectionOf>

/** The cards chosen for a bulk action, shared by the board, the table and the bar.
 * A card that a filter hides stays chosen, but is not among the picked ones. */
function selectionOf(visible: () => readonly BoardCard[]) {
  const ids = ref(new Set<string>())
  // Reasons are read when shown, so that they follow the language.
  const reasons = ref(new Map<string, Reason>())
  const picked = computed(() => visible().filter((task) => ids.value.has(task.id)))
  return {
    busy: ref(false),
    picked,
    has: (id: string) => ids.value.has(id),
    reason: (id: string) => reasons.value.get(id)?.(),
    toggle(id: string, on: boolean) {
      if (on) ids.value.add(id)
      else {
        ids.value.delete(id)
        reasons.value.delete(id)
      }
    },
    refuse(id: string, reason: Reason) {
      reasons.value.set(id, reason)
    },
    forgetReasons: () => reasons.value.clear(),
    clear() {
      ids.value.clear()
      reasons.value.clear()
    },
  }
}

export function provideBoardSelection(visible: () => readonly BoardCard[]) {
  const selection = selectionOf(visible)
  provide(selectionKey, selection)
  return selection
}

/** `null` where no board offers a selection. */
export const useBoardSelection = () => inject(selectionKey, null)
