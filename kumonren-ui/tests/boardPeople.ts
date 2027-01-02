import { computed, ref } from 'vue'
import type { BoardPeople } from '~/composables/useBoardPeople'

/** The people of a board for a component that gets them: `names` by id. */
export function boardPeople(names: Record<string, string> = {}, me = 'p1'): BoardPeople {
  return {
    me: () => me,
    colleagues: computed(() =>
      Object.entries(names)
        .filter(([id]) => id !== me)
        .map(([value, label]) => ({ value, label })),
    ),
    problem: ref(''),
    nameOf: (id) => names[id] ?? id,
    load: () => Promise.resolve(),
    cover: () => undefined,
  }
}
