import type { components, paths } from '~/types/api'
import { t } from '~/utils/i18n'
import { setBoardModel } from '~/utils/modelPurposes'

export type ModelSetting =
  paths['/api/v1/board/model']['get']['responses'][200]['content']['application/json']

/** One reading per board. Neither the chat selection nor its list of models is a default. */
export interface CardModels {
  setting: Ref<ModelSetting | undefined>
  problem: Ref<string>
  load(): Promise<void>
  configure(model: string | null): Promise<Outcome<unknown>>
  choose(task: string, body: components['schemas']['TaskModelChange']): Promise<Outcome<unknown>>
}

export function useCardModels(team?: string): CardModels {
  const api = useHub()
  const setting = shallowRef<ModelSetting>()
  const failure = shallowRef<Failure>()
  const problem = computed(() => (failure.value ? problemText(failure.value) : ''))
  const keys = retryKeys()
  let asked = 0

  async function load() {
    const mine = ++asked
    const read = await outcome(
      team === undefined
        ? api.GET('/api/v1/board/model')
        : api.GET('/api/v1/teams/{team}/board/model', { params: { path: { team } } }),
    )
    if (mine !== asked) return
    setting.value = read.ok ? read.data : undefined
    failure.value = read.ok ? undefined : read
  }

  async function configure(model: string | null) {
    const body = { model }
    const done = await setBoardModel(api, team ?? null, model, keys.of(body))
    keys.answered(body, done.ok ? 200 : done.status)
    await load()
    return done
  }

  async function choose(task: string, body: components['schemas']['TaskModelChange']) {
    const press = { task, body }
    const header = { 'idempotency-key': keys.of(press) }
    const done = await outcome(
      team === undefined
        ? api.POST('/api/v1/board/{task}/model', { params: { path: { task }, header }, body })
        : api.POST('/api/v1/teams/{team}/board/{task}/model', {
            params: { path: { team, task }, header },
            body,
          }),
    )
    keys.answered(press, done.ok ? 200 : done.status)
    if (!done.ok && done.code === 'invalid_model') await load()
    return done
  }

  return { setting, problem, load, configure, choose }
}

export const missingCardModel = () => t('cardModels.missing')

export function inheritModel(setting: ModelSetting) {
  return setting.model
    ? t('cardModels.boardSetting', { model: setting.model })
    : t('cardModels.inherit')
}

export function startProblem(task: BoardCard, setting?: ModelSetting): string {
  if (task.assignee !== agent) return ''
  if (!task.model) return missingCardModel()
  return setting && !setting.models.includes(task.model) ? modelUnavailable() : ''
}
