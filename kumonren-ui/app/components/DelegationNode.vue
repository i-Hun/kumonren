<script setup lang="ts">
import { t, numberText } from '~/utils/i18n'
import { dollars } from '~/utils/money'
import { taskStatus } from '~/utils/board'
import { sendMessage, stopTurn, pathOf } from '~/utils/conversationApi'
import type { components } from '~/types/api'

const props = defineProps<{
  board: BoardAdapter
  node: components['schemas']['DelegationNode']
  role: string
}>()
const emit = defineEmits<{ answered: [] }>()

const hub = useHub()
const run = computed(() => props.node.run)
const address = computed(() => ({
  team: props.board.personal ? null : props.board.key.slice('team/'.length),
  name: run.value?.conversation ?? '',
}))
const title = computed(() => props.node.title ?? t('delegation.chat'))
const states = computed(() => ({
  not_started: t('delegation.notStarted'),
  running: t('boards.runRunning'),
  waiting: t('boards.runWaiting'),
  stopping: t('boards.runStopping'),
  stopped: t('boards.runStopped'),
  done: t('boards.runDone'),
  failed: t('boards.runFailed'),
}))
const waits = computed(() => ({
  approval: t('delegation.waitsApproval'),
  question: t('delegation.waitsQuestion'),
  executors: t('delegation.waitsExecutors'),
  other: t('delegation.waitsOther'),
}))
const forPerson = computed(
  () => run.value?.waits_on === 'approval' || run.value?.waits_on === 'question',
)
const live = computed(() => run.value?.live_turn_id ?? null)
// The lead has no assignment here: it is directed in its conversation.
const executor = computed(() => !!run.value && run.value.instructions !== null)
// A finished answer is not continued: that would be a new request.
const continuable = computed(
  () => !live.value && (run.value?.state === 'stopped' || run.value?.state === 'failed'),
)
const duration = (seconds: number) =>
  seconds < 60
    ? t('delegation.seconds', { n: numberText(seconds) })
    : t('delegation.minutes', {
        m: numberText(Math.floor(seconds / 60)),
        s: numberText(seconds % 60),
      })

const text = ref('')
const busy = ref(false)
const problem = shallowRef<() => string>()
const keys = retryKeys()

async function act(request: () => Promise<Outcome<unknown>>) {
  busy.value = true
  problem.value = undefined
  const done = await request()
  if (!done.ok) problem.value = () => problemText(done)
  busy.value = false
  emit('answered')
  return done
}

async function send() {
  const message = text.value.trim()
  if (!message || busy.value) return
  const press = { conversation: address.value.name, message }
  const done = await act(() =>
    sendMessage(hub, address.value, message, [], undefined, keys.of(press)),
  )
  keys.answered(press, done.ok ? 200 : done.status)
  if (done.ok) text.value = ''
}

function stop() {
  const turn = live.value
  if (!turn || busy.value) return
  return act(() => stopTurn(hub, address.value, turn))
}
</script>

<template>
  <article class="space-y-2 py-3" :aria-current="node.current || undefined">
    <header class="space-y-1">
      <p class="text-sm text-muted">
        {{ role }}<template v-if="node.current"> · {{ t('delegation.thisTask') }}</template>
      </p>
      <h3 class="font-semibold wrap-anywhere">
        <ULink
          v-if="node.task_id && node.status && !node.current"
          :to="board.taskPath(node.task_id)"
          class="underline"
        >
          {{ title }}
        </ULink>
        <template v-else>{{ title }}</template>
      </h3>
      <p class="flex flex-wrap items-center gap-x-4 gap-y-1 text-sm">
        <span v-if="run" class="font-medium" :class="run.state === 'failed' && 'text-error'">
          {{ states[run.state] }}
        </span>
        <span v-else-if="node.status" class="font-medium">{{ taskStatus(node.status) }}</span>
        <span
          v-if="run?.waits_on"
          :class="forPerson ? 'font-medium text-highlighted' : 'text-muted'"
        >
          {{ waits[run.waits_on] }}
        </span>
        <span v-if="run?.tool" class="text-muted">
          {{ t('delegation.tool', { tool: run.tool }) }}
        </span>
      </p>
    </header>
    <p v-if="!run" class="text-sm text-muted">{{ t('delegation.private') }}</p>
    <template v-else>
      <dl class="flex flex-wrap gap-x-4 gap-y-1 text-sm text-muted">
        <div class="flex gap-1">
          <dt>{{ t('delegation.model') }}</dt>
          <dd class="wrap-anywhere">{{ run.model ?? t('delegation.unknown') }}</dd>
        </div>
        <div v-if="run.seconds !== null" class="flex gap-1">
          <dt>{{ t('delegation.duration') }}</dt>
          <dd>{{ duration(run.seconds) }}</dd>
        </div>
        <div class="flex gap-1">
          <dt>{{ t('delegation.tokens') }}</dt>
          <dd>
            <template v-if="run.input_tokens !== null && run.output_tokens !== null">
              {{
                t('delegation.tokenCount', {
                  input: numberText(run.input_tokens),
                  output: numberText(run.output_tokens),
                })
              }}
              <template v-if="run.usage_incomplete">{{ t('delegation.incomplete') }}</template>
            </template>
            <template v-else>{{ t('delegation.noUsage') }}</template>
          </dd>
        </div>
        <div v-if="run.cost_micro !== null" class="flex gap-1">
          <dt>{{ t('delegation.cost') }}</dt>
          <dd>{{ dollars(run.cost_micro) }}</dd>
        </div>
      </dl>
      <details v-if="run.instructions" class="text-sm">
        <summary class="cursor-pointer text-muted">{{ t('delegation.assignment') }}</summary>
        <p class="max-w-prose wrap-anywhere whitespace-pre-wrap">{{ run.instructions }}</p>
      </details>
      <div v-if="run.progress" class="text-sm">
        <p class="text-muted">{{ t('delegation.progress') }}</p>
        <p
          class="max-h-40 max-w-prose overflow-y-auto wrap-anywhere whitespace-pre-wrap"
          tabindex="0"
        >
          {{ run.progress }}
        </p>
      </div>
      <details v-if="run.result" class="text-sm">
        <summary class="cursor-pointer text-muted">{{ t('boards.result') }}</summary>
        <p class="max-w-prose wrap-anywhere whitespace-pre-wrap">{{ run.result }}</p>
      </details>
      <p v-if="run.failure" class="text-sm text-error">
        {{ t('delegation.failure', { code: run.failure }) }}
      </p>
      <FileLinks
        v-if="run.files.length"
        :address="address"
        :files="run.files"
        :label="t('delegation.files')"
      />
      <p v-if="run.followup" class="text-sm text-muted">
        {{ t('delegation.followup', { state: states[run.followup] }) }}
      </p>
      <ErrorNote v-if="problem" :text="problem()" />
      <form v-if="executor && (live || continuable)" class="flex gap-2" @submit.prevent="send">
        <UInput
          v-model="text"
          :aria-label="t(live ? 'delegation.steerLabel' : 'delegation.resumeLabel', { title })"
          :placeholder="t(live ? 'delegation.steerHint' : 'delegation.resumeHint')"
          class="min-w-0 grow"
        />
        <UButton
          type="submit"
          color="neutral"
          variant="outline"
          :loading="busy"
          :disabled="!text.trim()"
        >
          {{ t(live ? 'delegation.steer' : 'delegation.resume') }}
        </UButton>
      </form>
      <p v-if="executor && continuable" class="text-sm text-muted">
        {{ t('delegation.resumeNote') }}
      </p>
      <p class="flex flex-wrap items-center gap-3 text-sm">
        <UButton
          v-if="live"
          size="sm"
          color="neutral"
          variant="outline"
          :loading="busy"
          :aria-label="t('delegation.stopLabel', { title })"
          @click="stop"
        >
          {{ t('boards.stop') }}
        </UButton>
        <ULink :to="pathOf(address)" class="underline">{{ t('delegation.open') }}</ULink>
      </p>
    </template>
  </article>
</template>
