import { t } from '~/utils/i18n'
import type { TaskChange } from './useTaskAction'
import type { BoardAdapter } from './useTeamBoard'
import type { paths } from '~/types/api'
import { bytesOf, pathOf } from '~/utils/conversationApi'

type PersonalAction =
  paths['/api/v1/board/{task}/actions']['post']['requestBody']['content']['application/json']

export function usePersonalBoard(): BoardAdapter {
  const api = useHub()
  const session = useSessionStore()
  const path = '/board'
  const params = (task: string, key: string) => ({
    path: { task },
    header: { 'idempotency-key': key },
  })
  return {
    key: `person/${session.pagesOf}`,
    personal: true,
    models: useCardModels(),
    people: useBoardPeople(),
    get title() {
      return t('personalBoard.title')
    },
    get agentName() {
      return t('personalBoard.myAgent')
    },
    path,
    taskPath: (id) => `${path}/${encodeURIComponent(id)}`,
    conversationPath: (name) => pathOf({ team: null, name }),
    list: (idle = false) =>
      outcome(api.GET('/api/v1/board', { headers: idle ? { 'x-unattended': '1' } : {} })),
    read: (task, idle = false) =>
      outcome(
        api.GET('/api/v1/board/{task}', {
          params: { path: { task } },
          headers: idle ? { 'x-unattended': '1' } : {},
        }),
      ),
    checks: () => outcome(api.GET('/api/v1/board/checks')),
    create: ({ title, body, assignee, waits_for, model, priority, start_at, check }, key) =>
      outcome(
        api.POST('/api/v1/board', {
          params: { header: { 'idempotency-key': key } },
          body: { title, body, assignee, waits_for, model, priority, start_at, check },
        }),
      ),
    act(task, body: TaskChange<PersonalAction>, key) {
      const target = params(task, key)
      if ('comment' in body)
        return outcome(
          api.POST('/api/v1/board/{task}/comments', { params: target, body: body.comment }),
        )
      if ('edit' in body)
        return outcome(api.POST('/api/v1/board/{task}/edit', { params: target, body: body.edit }))
      return outcome(api.POST('/api/v1/board/{task}/actions', { params: target, body }))
    },
    files: (task) => outcome(api.GET('/api/v1/board/{task}/files', { params: { path: { task } } })),
    upload: (task, file) =>
      outcome(
        api.POST('/api/v1/board/{task}/files', {
          params: { path: { task }, query: { name: file.name } },
          ...bytesOf(file),
        }),
      ),
    removeFile: (task, id) =>
      outcome(api.DELETE('/api/v1/board/{task}/files/{id}', { params: { path: { task, id } } })),
    filePath: (task, id) =>
      `/api/v1${path}/${encodeURIComponent(task)}/files/${encodeURIComponent(id)}`,
    propose: (task, key) =>
      outcome(api.POST('/api/v1/board/{task}/proposal', { params: params(task, key) })),
    order: (task, body, key) =>
      outcome(api.POST('/api/v1/board/{task}/order', { params: params(task, key), body })),
    plans: {
      answer: (plan, action, key) =>
        outcome(
          api.POST('/api/v1/board/plans/{plan}', {
            params: { path: { plan }, header: { 'idempotency-key': key } },
            body: { action },
          }),
        ),
      ask: (ask, key) =>
        outcome(
          api.POST('/api/v1/board/plans', {
            params: { header: { 'idempotency-key': key } },
            body: { ask },
          }),
        ),
    },
  }
}
