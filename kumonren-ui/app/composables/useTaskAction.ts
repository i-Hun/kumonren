import { t, numberText } from '../utils/i18n'
import type { components, paths } from '~/types/api'

export type ActionRequest =
  paths['/api/v1/teams/{team}/board/{task}/actions']['post']['requestBody']['content']['application/json']

export type TaskChange<Action = ActionRequest> =
  | Action
  | { comment: components['schemas']['TaskCommentChange'] }
  | { edit: components['schemas']['TaskEdit'] }

/** A refused move may mean the board setting or the available choices changed. */
export async function showTaskRefusal(
  failure: Failure,
  models: CardModels,
  problem: Ref<(() => string) | undefined>,
) {
  const { code } = failure
  problem.value = code === 'model_not_selected' ? missingCardModel : () => problemText(failure)
  if (
    code === 'model_not_selected' ||
    code === 'model_unavailable' ||
    code === 'task_model_changed'
  )
    await models.load()
}

/** Sends the actions of one task. `problem` says why the last one was refused,
 * and `answered` refreshes the task unless sign-in will do it. */
export function useTaskAction(board: BoardAdapter, task: () => string, answered: () => void) {
  const session = useSessionStore()
  const keys = retryKeys()
  const problem = shallowRef<() => string>()
  const busy = ref(false)

  /** True if the hub did it. */
  async function act(request: TaskChange): Promise<boolean> {
    if (busy.value) return false
    busy.value = true
    problem.value = undefined
    const press = { task: task(), ...request }
    const done = await board.act(press.task, request, keys.of(press))
    keys.answered(press, done.ok ? 200 : done.status)
    if (!done.ok) {
      if ('comment' in request && done.code === 'invalid_text') {
        problem.value = () =>
          request.comment.action === 'answer'
            ? t('boards.invalidAnswer')
            : t('boards.invalidComment', { limit: numberText(4000, { useGrouping: false }) })
      } else if ('edit' in request && done.code === 'invalid_evidence_review') {
        problem.value = board.personal ? personalReviewDirective : () => t('boards.invalidEvidence')
      } else {
        await showTaskRefusal(done, board.models, problem)
      }
    }
    busy.value = false
    if (session.status === 'in') answered()
    return done.ok
  }

  return { act, problem, busy }
}
