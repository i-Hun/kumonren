import { mountSuspended } from '@nuxt/test-utils/runtime'
import { DOMWrapper, flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import BoardModelSetting from '~/components/BoardModelSetting.vue'
import BoardPlanCreate from '~/components/BoardPlanCreate.vue'
import CardModelEditor from '~/components/CardModelEditor.vue'
import { hubStandIn, json, refused } from '../hubStandIn'

const board = '/api/v1/teams/ops/board'
const model = 'Swift / Быстрая'
const setting = { model, models: [model], can_edit: true }
const dialog = () => new DOMWrapper(document.body).get('[role=dialog]')
let page: VueWrapper | undefined

beforeEach(() => {
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  locale.value = 'en'
  return () => {
    locale.value = previous
  }
})

afterEach(() => {
  page?.unmount()
  page = undefined
  vi.unstubAllGlobals()
})

it('translates a board setting read failure without loading again', async () => {
  const hub = hubStandIn({ [`GET ${board}/model`]: [refused('try_again', 503)] })
  vi.stubGlobal('fetch', hub.fetch)
  page = await mountSuspended(BoardModelSetting, {
    props: { source: markRaw(useCardModels('ops')) },
  })
  await page.get('button').trigger('click')
  await vi.waitFor(() => expect(dialog().text()).toContain('The hub cannot do this right now.'))
  useNuxtApp().$i18n.locale.value = 'ru'
  await nextTick()
  expect(dialog().text()).toContain('Модель доски')
  expect(dialog().text()).toContain('Сейчас хаб не может выполнить запрос.')
  expect(hub.to('GET', `${board}/model`)).toHaveLength(1)
})

it('keeps a retired model name but translates its source, field and warning', async () => {
  const source = markRaw(useCardModels('ops'))
  source.setting.value = setting
  page = await mountSuspended(CardModelEditor, {
    props: {
      source,
      task: {
        id: 't1',
        model: 'Atlas / Архив',
        status: 'ready',
        model_source: 'chat',
        revision: 0,
      },
    },
  })
  expect(page.text()).toContain('Atlas / Архив · from chat')
  expect(page.text()).toContain(`Board setting: ${model}`)
  expect(page.text()).toContain('This model is no longer available.')
  useNuxtApp().$i18n.locale.value = 'ru'
  await nextTick()
  expect(page.text()).toContain('Atlas / Архив · из чата')
  expect(page.text()).toContain(`Настройка доски: ${model}`)
  expect(page.text()).toContain('Эта модель больше недоступна.')
  expect(page.find('[aria-label="Модель карточки"]').exists()).toBe(true)
})

it('switches the open plan dialog and its submission error without losing the draft', async () => {
  const hub = hubStandIn({
    [`GET ${board}/model`]: [json({ ...setting, model: null })],
    [`POST ${board}/plan`]: [refused('try_again', 503)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const team = useTeamBoard('ops')
  page = await mountSuspended(BoardPlanCreate, {
    props: { models: markRaw(team.models), plan: team.plan! },
  })
  await page.get('button').trigger('click')
  await vi.waitFor(() => expect(dialog().text()).toContain('Choose later'))
  const draft = 'Check totals\nСверить отчёт'
  await dialog().get('[aria-label="Task titles"]').setValue(draft)
  await dialog().get('form').trigger('submit')
  await flushPromises()
  expect(dialog().text()).toContain('The hub cannot do this right now.')
  useNuxtApp().$i18n.locale.value = 'ru'
  await nextTick()
  expect(dialog().text()).toContain('Добавить план')
  expect(dialog().text()).toContain('Выбрать позже')
  expect(dialog().text()).toContain('Сейчас хаб не может выполнить запрос.')
  expect(dialog().find('[aria-label="Модель плана"]').exists()).toBe(true)
  expect((dialog().get('[aria-label="Названия задач"]').element as HTMLTextAreaElement).value).toBe(
    draft,
  )
  expect(hub.to('POST', `${board}/plan`)[0]!.body).toEqual({
    model: null,
    cards: [
      { title: 'Check totals', assignee: 'agent' },
      { title: 'Сверить отчёт', assignee: 'agent' },
    ],
  })
})
