<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'

type Task = components['schemas']['BoardTaskWithBody']
const props = defineProps<{
  board: BoardAdapter
  task: Task
  evidenceRequired: boolean
  held: boolean
  /** The other tasks of the board. */
  others: components['schemas']['BoardTask'][]
  run: string | null
}>()
const emit = defineEmits<{ answered: [] }>()

const session = useSessionStore()
const {
  act: send,
  problem,
  busy,
} = useTaskAction(
  props.board,
  () => props.task.id,
  () => emit('answered'),
)
const result = ref('')
const confirming = shallowRef<Task>()
const note = ref('')
const missingNote = computed(() => props.evidenceRequired && !note.value.trim())
const parent = ref<string>()
const assignee = ref('')

const actions = computed(() =>
  actionsFor(props.task, session.person?.id ?? '', props.run, props.board.personal),
)
const automatic = computed(() => props.board.personal && assignee.value === agent)
const assignmentHeld = computed(
  () =>
    !assignee.value ||
    (automatic.value &&
      (props.held ||
        !props.task.model ||
        !props.board.models.setting.value?.models.includes(props.task.model))),
)
const can = (action: Action) => actions.value.includes(action)

// What is chosen follows the task, until the person chooses.
watch(
  () => props.task.assignment,
  () => {
    assignee.value = props.task.assignee ?? (props.board.personal ? '' : 'nobody')
    confirming.value = undefined
  },
  { immediate: true },
)
watch(
  [() => props.task.revision, () => props.task.model, () => can('start'), () => props.held],
  () => (confirming.value = undefined),
)
const assignees = computed(() => {
  const items = taskAssignees(props.board.personal, session.person?.id ?? '')
  const now = props.task.assignee
  if (now && !items.some((item) => item.value === now)) items.push({ value: now, label: now })
  return items
})
// A cancelled task is never done.
const parents = computed(() =>
  props.others
    .filter((other) => other.id !== props.task.id && other.status !== 'cancelled')
    .filter((other) => !props.task.waits_for.includes(other.id))
    .map((other) => ({ value: other.id, label: other.title })),
)
watchEffect(() => {
  const chosen = parent.value
  if (chosen && (!can('link') || !parents.value.some((item) => item.value === chosen)))
    parent.value = undefined
})
const titleOf = (id: string) => props.others.find((other) => other.id === id)?.title ?? id

async function act(request: ActionRequest) {
  if (!(await send(request))) return
  result.value = ''
  note.value = ''
  parent.value = undefined
}

function assign() {
  if (assignmentHeld.value) return
  return act({
    action: 'assign',
    assignee: !props.board.personal && assignee.value === 'nobody' ? null : assignee.value,
    assignment: props.task.assignment,
    ...(automatic.value && props.task.model && { model: props.task.model }),
  })
}

/** An action on the attempt that the screen shows. */
function onAttempt(action: 'start' | 'release' | 'accept' | 'unblock' | 'stop') {
  if (needsConfirmation(props.task, action)) {
    confirming.value = props.task
    return
  }
  return act(moveRequest(props.task, action, ''))
}

function confirmStart() {
  if (!confirming.value) return
  const request = moveRequest(confirming.value, 'start', '')
  confirming.value = undefined
  return act(request)
}
</script>

<template>
  <section class="space-y-4">
    <ErrorNote v-if="problem" :text="problem()" />
    <AgentStart
      v-if="confirming && can('start')"
      :task="confirming"
      @confirm="confirmStart"
      @cancel="confirming = undefined"
    />
    <div class="flex flex-wrap gap-2">
      <UButton
        v-if="can('start') && !confirming"
        :loading="busy"
        :disabled="held"
        @click="onAttempt('start')"
        >{{ t('boards.start') }}</UButton
      >
      <UButton v-if="can('accept')" :loading="busy" @click="onAttempt('accept')">{{
        t('boards.accept')
      }}</UButton>
      <UButton v-if="can('unblock')" :loading="busy" @click="onAttempt('unblock')">{{
        t('boards.unblock')
      }}</UButton>
      <UButton
        v-if="can('stop')"
        color="neutral"
        variant="outline"
        :loading="busy"
        @click="onAttempt('stop')"
        >{{ t('boards.stop') }}</UButton
      >
      <UButton
        v-if="can('release')"
        color="neutral"
        variant="outline"
        :loading="busy"
        @click="onAttempt('release')"
      >
        {{ t('boards.release') }}
      </UButton>
      <UButton
        v-if="can('cancel')"
        color="error"
        variant="outline"
        :loading="busy"
        @click="act({ action: 'cancel' })"
      >
        {{ t('boards.cancelTask') }}
      </UButton>
    </div>
    <form
      v-if="can('finish')"
      class="space-y-2"
      @submit.prevent="result.trim() && act(moveRequest(task, 'finish', result))"
    >
      <UTextarea
        v-model="result"
        :aria-label="t('boards.result')"
        :placeholder="t('boards.result')"
        class="w-full"
      />
      <UButton type="submit" :loading="busy" :disabled="!result.trim()">{{
        t('boards.finish')
      }}</UButton>
    </form>
    <form
      v-if="can('send_back')"
      class="flex gap-2"
      @submit.prevent="
        !missingNote && act({ action: 'send_back', revision: task.revision, note: note || null })
      "
    >
      <UInput
        v-model="note"
        :aria-label="t('boards.note')"
        :required="evidenceRequired"
        :placeholder="evidenceRequired ? t('boards.changesRequired') : t('boards.changes')"
        class="min-w-0 grow"
      />
      <UButton
        type="submit"
        color="neutral"
        variant="outline"
        :loading="busy"
        :disabled="missingNote"
      >
        {{ t('boards.sendBack') }}
      </UButton>
    </form>
    <form
      v-if="can('assign') && !evidenceRequired"
      class="flex flex-wrap items-end gap-2"
      @submit.prevent="assign"
    >
      <URadioGroup
        v-model="assignee"
        :legend="t('boards.assignee')"
        orientation="horizontal"
        :items="assignees"
        :ui="{ fieldset: 'min-h-8 flex-wrap items-center', label: 'wrap-anywhere' }"
      />
      <UButton
        type="submit"
        color="neutral"
        variant="outline"
        :disabled="assignmentHeld"
        :loading="busy"
        >{{ t('boards.assign') }}</UButton
      >
      <p v-if="automatic" class="w-full text-sm text-muted">
        <template v-if="assignmentHeld">{{ t('personalBoard.chooseBeforeAssign') }}</template>
        <template v-else>{{ t('personalBoard.automatic', { model: task.model }) }}</template>
      </p>
    </form>
    <ul v-if="can('unlink')" class="space-y-1">
      <li v-for="id in task.waits_for" :key="id">
        <UButton
          size="xs"
          color="neutral"
          variant="outline"
          class="max-w-full text-left wrap-anywhere"
          :loading="busy"
          @click="act({ action: 'unlink', waits_for: [id] })"
        >
          {{ t('boards.stopWaiting', { title: titleOf(id) }) }}
        </UButton>
      </li>
    </ul>
    <form
      v-if="can('link') && parents.length"
      class="flex gap-2"
      @submit.prevent="parent && act({ action: 'link', waits_for: [parent] })"
    >
      <USelect
        v-model="parent"
        :aria-label="t('boards.prerequisite')"
        :items="parents"
        class="min-w-48"
      />
      <UButton
        type="submit"
        color="neutral"
        variant="outline"
        :loading="busy"
        :disabled="!parent"
        >{{ t('boards.waitForIt') }}</UButton
      >
    </form>
  </section>
</template>
