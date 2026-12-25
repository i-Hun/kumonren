<script setup lang="ts">
import type { components, paths } from '~/types/api'

type Task = components['schemas']['BoardTaskWithBody']
type Request =
  paths['/api/v1/teams/{team}/board/{task}/actions']['post']['requestBody']['content']['application/json']

const props = defineProps<{
  team: string
  task: Task
  /** The other tasks of the board. */
  others: components['schemas']['BoardTask'][]
  run: string | null
}>()
const emit = defineEmits<{ answered: [] }>()

const api = useHub()
const session = useSessionStore()
const keys = retryKeys()
const problem = ref('')
const busy = ref(false)
const result = ref('')
const note = ref('')
const parent = ref<string>()
const assignee = ref('')

const actions = computed(() => actionsFor(props.task, session.person?.id ?? '', props.run))
const can = (action: Action) => actions.value.includes(action)

// What is chosen follows the task, until the person chooses.
watch(
  () => props.task.assignment,
  () => (assignee.value = props.task.assignee ?? 'nobody'),
  { immediate: true },
)
const assignees = computed(() => {
  const items = [
    { value: 'nobody', label: 'Nobody' },
    { value: session.person?.id ?? '', label: 'Me' },
    { value: agent, label: 'The agent' },
  ]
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
const titleOf = (id: string) => props.others.find((other) => other.id === id)?.title ?? id

async function act(request: Request) {
  if (busy.value) return
  busy.value = true
  problem.value = ''
  const press = { task: props.task.id, ...request }
  const done = await outcome(
    api.POST('/api/v1/teams/{team}/board/{task}/actions', {
      params: {
        path: { team: props.team, task: props.task.id },
        header: { 'idempotency-key': keys.of(press) },
      },
      body: request,
    }),
  )
  keys.answered(press, done.ok ? 200 : done.status)
  if (done.ok) {
    result.value = ''
    note.value = ''
    parent.value = undefined
  } else problem.value = problemText(done)
  busy.value = false
  emit('answered')
}

/** An action on the attempt that the screen shows. */
function onAttempt(action: 'start' | 'release' | 'accept' | 'unblock' | 'stop') {
  return act({ action, revision: props.task.revision })
}
</script>

<template>
  <section class="space-y-3">
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <div class="flex flex-wrap gap-2">
      <UButton v-if="can('start')" :loading="busy" @click="onAttempt('start')">Start</UButton>
      <UButton v-if="can('accept')" :loading="busy" @click="onAttempt('accept')">Accept</UButton>
      <UButton v-if="can('unblock')" :loading="busy" @click="onAttempt('unblock')">Unblock</UButton>
      <UButton v-if="can('stop')" :loading="busy" @click="onAttempt('stop')">Stop</UButton>
      <UButton
        v-if="can('release')"
        color="neutral"
        variant="subtle"
        :loading="busy"
        @click="onAttempt('release')"
      >
        Release
      </UButton>
      <UButton
        v-if="can('cancel')"
        color="error"
        variant="subtle"
        :loading="busy"
        @click="act({ action: 'cancel' })"
      >
        Cancel task
      </UButton>
    </div>
    <form
      v-if="can('finish')"
      class="space-y-2"
      @submit.prevent="act({ action: 'finish', revision: task.revision, result: result || null })"
    >
      <UTextarea v-model="result" aria-label="Result" placeholder="Result" class="w-full" />
      <UButton type="submit" :loading="busy">Finish</UButton>
    </form>
    <form
      v-if="can('send_back')"
      class="flex gap-2"
      @submit.prevent="act({ action: 'send_back', revision: task.revision, note: note || null })"
    >
      <UInput v-model="note" aria-label="Note" placeholder="What to change" class="grow" />
      <UButton type="submit" color="neutral" variant="subtle" :loading="busy">Send back</UButton>
    </form>
    <form
      v-if="can('assign')"
      class="flex flex-wrap items-end gap-2"
      @submit.prevent="
        act({
          action: 'assign',
          assignee: assignee === 'nobody' ? null : assignee,
          assignment: task.assignment,
        })
      "
    >
      <URadioGroup
        v-model="assignee"
        legend="Assignee"
        orientation="horizontal"
        :items="assignees"
      />
      <UButton type="submit" :loading="busy">Assign</UButton>
    </form>
    <ul v-if="can('unlink')" class="space-y-1">
      <li v-for="id in task.waits_for" :key="id">
        <UButton
          size="xs"
          color="neutral"
          variant="subtle"
          :loading="busy"
          @click="act({ action: 'unlink', waits_for: [id] })"
        >
          Stop waiting for {{ titleOf(id) }}
        </UButton>
      </li>
    </ul>
    <form
      v-if="can('link') && parents.length"
      class="flex gap-2"
      @submit.prevent="parent && act({ action: 'link', waits_for: [parent] })"
    >
      <USelect v-model="parent" aria-label="Task to wait for" :items="parents" class="min-w-48" />
      <UButton type="submit" :loading="busy" :disabled="!parent">Wait for it</UButton>
    </form>
  </section>
</template>
