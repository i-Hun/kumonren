import type { paths } from '~/types/api'

export type ActionRequest =
  paths['/api/v1/teams/{team}/board/{task}/actions']['post']['requestBody']['content']['application/json']

/** Sends the actions of one task. `problem` says why the last one was refused,
 * and `answered` runs after every answer. */
export function useTaskAction(team: string, task: () => string, answered: () => void) {
  const api = useHub()
  const keys = retryKeys()
  const problem = ref('')
  const busy = ref(false)

  /** True if the hub did it. */
  async function act(request: ActionRequest): Promise<boolean> {
    if (busy.value) return false
    busy.value = true
    problem.value = ''
    const press = { task: task(), ...request }
    const done = await outcome(
      api.POST('/api/v1/teams/{team}/board/{task}/actions', {
        params: {
          path: { team, task: task() },
          header: { 'idempotency-key': keys.of(press) },
        },
        body: request,
      }),
    )
    keys.answered(press, done.ok ? 200 : done.status)
    if (!done.ok) problem.value = problemText(done)
    busy.value = false
    answered()
    return done.ok
  }

  return { act, problem, busy }
}
