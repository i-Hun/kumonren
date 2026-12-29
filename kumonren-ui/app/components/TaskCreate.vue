<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'

const props = defineProps<{
  board: BoardAdapter
  tasks: components['schemas']['BoardTask'][]
  draft?: boolean
}>()
const emit = defineEmits<{ answered: [created: boolean] }>()

const session = useSessionStore()
const keys = retryKeys()
const title = ref('')
const body = ref('')
const model = ref<string | null>(null)
const { setting, problem: modelProblem } = props.board.models
const assignee = ref(props.draft ? 'draft' : props.board.personal ? 'me' : 'nobody')
const automatic = computed(() => props.board.personal && assignee.value === agent)
const effectiveModel = computed(
  () => model.value ?? (automatic.value ? setting.value?.model : null),
)
const held = computed(
  () =>
    automatic.value &&
    (!effectiveModel.value || !setting.value?.models.includes(effectiveModel.value)),
)
const priority = ref<Priority>('normal')
const check = ref(emptyCheck())
const offered = shallowRef<ResultChecks>()
const checkProblem = shallowRef<() => string>()
// Asked again for each task of the agent: rights and published agents change.
watch(
  () => assignee.value === agent,
  async (chosen) => {
    check.value = emptyCheck()
    if (!chosen) return
    const read = await props.board.checks()
    offered.value = read.ok ? read.data : undefined
    checkProblem.value = read.ok ? undefined : () => problemText(read)
  },
  { immediate: true },
)
const waitsFor = ref<string[]>([])
const problem = shallowRef<() => string>()
const busy = ref(false)
const startAt = ref('')

const assignees = computed(() => taskAssignees(props.board.personal, 'me'))
// A cancelled task is never done.
const open = computed(() =>
  props.tasks
    .filter((task) => task.status !== 'done' && task.status !== 'cancelled')
    .map((task) => ({ value: task.id, label: task.title })),
)

async function add() {
  if (busy.value || held.value || !title.value.trim() || !session.person) return
  problem.value = undefined
  const read = assignee.value === agent ? checkRequest(check.value) : {}
  if ('field' in read) {
    problem.value = () => problemText({ status: 422, code: 'invalid', field: read.field })
    return
  }
  const at = assignee.value === agent && startAt.value ? unixSeconds(startAt.value) : null
  busy.value = true
  const chosen = assignee.value === 'me' ? session.person.id : assignee.value
  const request = {
    title: title.value,
    body: body.value,
    assignee: assignee.value === 'nobody' ? null : chosen,
    waits_for: waitsFor.value,
    ...(priority.value !== 'normal' && { priority: priority.value }),
    ...(effectiveModel.value && { model: effectiveModel.value }),
    ...read,
    ...(at !== null && { start_at: at }),
  }
  const done = await props.board.create(request, keys.of(request))
  keys.answered(request, done.ok ? 200 : done.status)
  if (done.ok) {
    title.value = ''
    body.value = ''
    model.value = null
    priority.value = 'normal'
    waitsFor.value = []
    check.value = emptyCheck()
    startAt.value = ''
  } else {
    problem.value =
      props.board.personal && done.code === 'invalid_agent_review' && !read.check
        ? personalReviewDirective
        : () => problemText(done)
    if (done.code === 'invalid_model') await props.board.models.load()
  }
  busy.value = false
  emit('answered', done.ok)
}
</script>

<template>
  <PageSection :title="t('boards.newTask')">
    <form class="space-y-4" @submit.prevent="add">
      <UInput
        v-model="title"
        :aria-label="t('boards.title')"
        :placeholder="t('boards.title')"
        class="w-full"
      />
      <UTextarea
        v-model="body"
        :aria-label="t('boards.body')"
        :placeholder="t('boards.whatToDo')"
        class="w-full"
      />
      <CardModelSelect
        v-if="setting"
        v-model="model"
        :label="t('cardModels.cardModel')"
        :models="setting.models"
        :inherit="setting.model ? inheritModel(setting) : t('cardModels.chooseLater')"
        :disabled="busy"
      />
      <ErrorNote v-else-if="modelProblem" :text="modelProblem" />
      <label class="flex items-center gap-2 text-sm">
        {{ t('boardTools.priority') }}
        <USelect
          v-model="priority"
          :items="priorityItems"
          :aria-label="t('boardTools.newPriority')"
          class="w-32"
        />
      </label>
      <URadioGroup
        v-model="assignee"
        :legend="t('boards.assignee')"
        orientation="horizontal"
        :items="assignees"
        :ui="{ fieldset: 'flex-wrap' }"
      />
      <p v-if="automatic" class="text-sm text-muted">
        <template v-if="held">{{
          effectiveModel ? modelUnavailable() : missingCardModel()
        }}</template>
        <template v-else>{{ t('personalBoard.automatic', { model: effectiveModel }) }}</template>
      </p>
      <p v-else-if="assignee === 'draft'" class="text-sm text-muted">
        {{ t('personalBoard.draftIdle') }}
      </p>
      <template v-if="assignee === agent">
        <ResultCheckFields
          v-if="offered"
          v-model="check"
          :offered="offered"
          :personal="board.personal"
        />
        <ErrorNote v-else-if="checkProblem" :text="checkProblem()" />
      </template>
      <UFormField
        v-if="assignee === agent"
        :label="t('boardTools.startAt')"
        :hint="t('boardTools.optionalLocalTime')"
      >
        <UInput v-model="startAt" :aria-label="t('boardTools.startAt')" type="datetime-local" />
      </UFormField>
      <UCheckboxGroup
        v-if="open.length"
        v-model="waitsFor"
        :legend="t('boards.waitsFor')"
        :items="open"
        :ui="{ label: 'wrap-anywhere' }"
      />
      <UButton type="submit" :loading="busy" :disabled="held || !title.trim()">{{
        t('boards.addTask')
      }}</UButton>
      <ErrorNote v-if="problem" :text="problem()" />
    </form>
  </PageSection>
</template>
