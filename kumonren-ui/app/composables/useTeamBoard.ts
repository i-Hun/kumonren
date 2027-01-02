import { t } from '../utils/i18n'
import type { TaskChange } from './useTaskAction'
import type { paths } from '~/types/api'
import type { ChatFile } from '~/types/chat'
import { bytesOf, pathOf } from '~/utils/conversationApi'

export type BoardKey = `team/${string}` | `person/${string}`
export type BoardDetail =
  paths['/api/v1/teams/{team}/board/{task}']['get']['responses'][200]['content']['application/json'] &
    // Only a personal card has a rule of autonomy.
    Partial<
      Pick<
        paths['/api/v1/board/{task}']['get']['responses'][200]['content']['application/json'],
        'rule'
      >
    >
export interface BoardAdapter {
  key: BoardKey
  personal: boolean
  models: CardModels
  people: BoardPeople
  title: string
  agentName: string
  path: string
  taskPath(id: string): string
  conversationPath(name: string): string
  list(idle?: boolean): Promise<Outcome<BoardList>>
  read(task: string, idle?: boolean): Promise<Outcome<BoardDetail>>
  checks(): Promise<Outcome<ResultChecks>>
  create(body: CreateRequest, key: string): Promise<Outcome<unknown>>
  plan?(body: PlanRequest, key: string): Promise<Outcome<unknown>>
  act(task: string, body: TaskChange, key: string): Promise<Outcome<unknown>>
  order(task: string, body: OrderRequest, key: string): Promise<Outcome<unknown>>
  files(task: string): Promise<Outcome<{ files: ChatFile[] }>>
  upload(task: string, file: File): Promise<Outcome<ChatFile>>
  filePath(task: string, id: string): string
  removeFile(task: string, id: string): Promise<Outcome<unknown>>
  propose(task: string, key: string): Promise<Outcome<{ cards: ProposedCard[] }>>
  /** Plans of the agent, which only a personal board holds. */
  plans?: {
    answer(project: string, action: 'start' | 'discard', key: string): Promise<Outcome<unknown>>
    ask(value: boolean, key: string): Promise<Outcome<unknown>>
  }
}
export type ProposedCard = { title: string; body: string }
export type HeldPlan = NonNullable<BoardList['plans']>[number]
export type BoardList = { tasks: BoardCard[] } & Partial<
  Pick<
    paths['/api/v1/board']['get']['responses'][200]['content']['application/json'],
    'plans' | 'ask_before_plan'
  >
>
type PlanRequest =
  paths['/api/v1/teams/{team}/board/plan']['post']['requestBody']['content']['application/json']
type CreateRequest =
  paths['/api/v1/teams/{team}/board']['post']['requestBody']['content']['application/json']
type TeamOrder =
  paths['/api/v1/teams/{team}/board/{task}/order']['post']['requestBody']['content']['application/json']
export type ResultChecks =
  paths['/api/v1/board/checks']['get']['responses'][200]['content']['application/json']
export type OrderRequest =
  paths['/api/v1/board/{task}/order']['post']['requestBody']['content']['application/json']

/** The routes and transport of this board. Components only deal in tasks and moves. */
export function useTeamBoard(team: string): BoardAdapter {
  const api = useHub()
  const path = `/teams/${encodeURIComponent(team)}/board`
  const params = (task: string, key: string) => ({
    path: { team, task },
    header: { 'idempotency-key': key },
  })
  return {
    key: `team/${team}`,
    personal: false,
    models: useCardModels(team),
    people: useBoardPeople(team),
    get title() {
      return t('boards.boardOf', { team })
    },
    get agentName() {
      return t('boards.teamName', { team })
    },
    path,
    taskPath: (id: string) => `${path}/${encodeURIComponent(id)}`,
    conversationPath: (name: string) => pathOf({ team, name }),
    list: (idle = false) =>
      outcome(
        api.GET('/api/v1/teams/{team}/board', {
          params: { path: { team } },
          headers: idle ? { 'x-unattended': '1' } : {},
        }),
      ),
    read: (task: string, idle = false) =>
      outcome(
        api.GET('/api/v1/teams/{team}/board/{task}', {
          params: { path: { team, task } },
          headers: idle ? { 'x-unattended': '1' } : {},
        }),
      ),
    checks: () =>
      outcome(api.GET('/api/v1/teams/{team}/board/checks', { params: { path: { team } } })),
    create: (body: CreateRequest, key: string) =>
      outcome(
        api.POST('/api/v1/teams/{team}/board', {
          params: { path: { team }, header: { 'idempotency-key': key } },
          body,
        }),
      ),
    plan: (body, key) =>
      outcome(
        api.POST('/api/v1/teams/{team}/board/plan', {
          params: { path: { team }, header: { 'idempotency-key': key } },
          body,
        }),
      ),
    act(task, body, key) {
      const target = params(task, key)
      if ('comment' in body)
        return outcome(
          api.POST('/api/v1/teams/{team}/board/{task}/comments', {
            params: target,
            body: body.comment,
          }),
        )
      if ('edit' in body)
        return outcome(
          api.POST('/api/v1/teams/{team}/board/{task}/edit', { params: target, body: body.edit }),
        )
      return outcome(
        api.POST('/api/v1/teams/{team}/board/{task}/actions', { params: target, body }),
      )
    },
    files: (task) =>
      outcome(
        api.GET('/api/v1/teams/{team}/board/{task}/files', { params: { path: { team, task } } }),
      ),
    upload: (task, file) =>
      outcome(
        api.POST('/api/v1/teams/{team}/board/{task}/files', {
          params: { path: { team, task }, query: { name: file.name } },
          ...bytesOf(file),
        }),
      ),
    removeFile: (task, id) =>
      outcome(
        api.DELETE('/api/v1/teams/{team}/board/{task}/files/{id}', {
          params: { path: { team, task, id } },
        }),
      ),
    filePath: (task, id) =>
      `/api/v1${path}/${encodeURIComponent(task)}/files/${encodeURIComponent(id)}`,
    propose: (task, key) =>
      outcome(
        api.POST('/api/v1/teams/{team}/board/{task}/proposal', { params: params(task, key) }),
      ),
    order: (task: string, body: TeamOrder, key: string) =>
      outcome(
        api.POST('/api/v1/teams/{team}/board/{task}/order', { params: params(task, key), body }),
      ),
  }
}
