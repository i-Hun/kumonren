<script setup lang="ts">
import type { Checkpoint, CheckpointChanges, Checkpoints } from '~/types/chat'
import { listCheckpoints, readCheckpoint, restoreCheckpoint } from '~/utils/conversationApi'
import { dateTime } from '~/utils/dateTime'
import { t } from '~/utils/i18n'
import { problemText, type Failure, type Outcome } from '~/utils/outcome'

/** The files as they were before the agent changed them in this conversation. */
const { conversation } = defineProps<{ conversation: string }>()

const hub = useHub()
const open = ref(false)
const list = shallowRef<Checkpoints | null>(null)
/** What was saved and what could not be, by time. */
const rows = computed(() =>
  [
    ...(list.value?.checkpoints ?? []).map((saved) => ({ ...saved, saved })),
    ...(list.value?.missed ?? []).map((missed) => ({ ...missed, saved: null })),
  ].sort((a, b) => b.time - a.time),
)
/** Whether the conversation works on a card, which has files of its own. */
const ofCard = computed(() => typeof list.value?.task_id === 'string')
const chosen = shallowRef<Checkpoint | null>(null)
const changes = shallowRef<CheckpointChanges | null>(null)
const problem = shallowRef<Failure | null>(null)
const confirming = ref(false)
const restoring = ref(false)
const restored = ref(false)
const restoreButton = useTemplateRef('restoreButton')
const backButton = useTemplateRef('backButton')
const confirmButton = useTemplateRef('confirmButton')
/** Grows with every reading: a late answer does not speak for a later one. */
let reading = 0

async function read<T>(request: () => Promise<Outcome<T>>, take: (data: T) => void) {
  const now = ++reading
  problem.value = null
  const done = await request()
  if (now !== reading) return
  if (done.ok) take(done.data)
  else problem.value = done
}

function readList() {
  return read(
    () => listCheckpoints(hub, conversation),
    (data) => (list.value = data),
  )
}

function start() {
  list.value = null
  restored.value = false
  restoring.value = false
  back()
  void readList()
}

function back() {
  chosen.value = null
  changes.value = null
  confirming.value = false
  problem.value = null
}

async function choose(one: Checkpoint) {
  back()
  restored.value = false
  chosen.value = one
  await nextTick()
  backButton.value?.$el.focus()
  await read(
    () => readCheckpoint(hub, conversation, one.id),
    (data) => (changes.value = data),
  )
}

async function ask() {
  confirming.value = true
  await nextTick()
  confirmButton.value?.$el.focus()
}

async function restore() {
  const one = chosen.value!
  const now = ++reading
  restoring.value = true
  problem.value = null
  const done = await restoreCheckpoint(hub, conversation, one.id)
  // Also when another checkpoint is open by now.
  restoring.value = false
  if (now !== reading) return
  if (done.ok) {
    back()
    restored.value = true
    await readList()
    return
  }
  confirming.value = false
  problem.value = done
  await nextTick()
  restoreButton.value?.$el.focus()
}

watch(open, (is) => {
  if (is) start()
  else reading += 1
})
watch(
  () => conversation,
  () => (open.value = false),
)

const when = (time: number) => dateTime(new Date(time * 1000).toISOString())

const status = {
  added: 'chat.fileAdded',
  removed: 'chat.fileRemoved',
  changed: 'chat.fileChanged',
} as const
</script>

<template>
  <UModal
    v-model:open="open"
    :title="t('chat.checkpoints')"
    :description="t(ofCard ? 'chat.checkpointsHintCard' : 'chat.checkpointsHint')"
    :ui="{ content: 'max-w-2xl' }"
  >
    <UButton color="neutral" variant="ghost" size="sm" icon="i-lucide-history">
      {{ t('chat.checkpoints') }}
    </UButton>
    <template #body>
      <div class="grid min-w-0 grid-cols-1 gap-4">
        <p v-if="restored" role="status">{{ t('chat.restored') }}</p>
        <ErrorNote v-if="problem" :text="problemText(problem)" />
        <template v-if="chosen">
          <div>
            <UButton
              ref="backButton"
              color="neutral"
              variant="ghost"
              icon="i-lucide-arrow-left"
              @click="back"
            >
              {{ t('chat.checkpointBack') }}
            </UButton>
          </div>
          <p class="font-semibold wrap-anywhere">{{ when(chosen.time) }} · {{ chosen.message }}</p>
          <p v-if="!changes && !problem" class="text-muted">{{ t('chat.loading') }}</p>
          <template v-if="changes">
            <p v-if="changes.files.length === 0" class="text-muted">
              {{ t('chat.checkpointNoChanges') }}
            </p>
            <ul v-else class="grid gap-1 text-sm">
              <li v-for="file in changes.files" :key="file.path" class="flex gap-2">
                <span class="shrink-0 text-muted">{{ t(status[file.status]) }}</span>
                <span class="font-mono wrap-anywhere">{{ file.path }}</span>
              </li>
            </ul>
            <CodeBlock v-if="changes.patch" :code="changes.patch" language="diff" />
            <p v-if="changes.cut" class="text-sm text-muted">{{ t('chat.checkpointCut') }}</p>
          </template>
          <div v-if="confirming" class="grid gap-3">
            <p>{{ t(ofCard ? 'chat.restoreConfirmCard' : 'chat.restoreConfirm') }}</p>
            <div class="flex flex-wrap justify-end gap-2.5">
              <UButton
                color="neutral"
                variant="outline"
                :disabled="restoring"
                @click="confirming = false"
              >
                {{ t('chat.cancel') }}
              </UButton>
              <UButton ref="confirmButton" :loading="restoring" @click="restore">
                {{ t('chat.restoreNow') }}
              </UButton>
            </div>
          </div>
          <div v-else class="flex justify-end">
            <UButton ref="restoreButton" @click="ask">{{ t('chat.restore') }}</UButton>
          </div>
        </template>
        <template v-else>
          <p v-if="!list && !problem" class="text-muted">{{ t('chat.loading') }}</p>
          <p v-else-if="list && rows.length === 0" class="text-muted">
            {{ t('chat.checkpointsEmpty') }}
          </p>
          <ul v-else-if="list" class="grid min-w-0 grid-cols-1 gap-1">
            <li
              v-for="one in rows"
              :key="one.saved?.id ?? `missed ${one.turn_id} ${one.time}`"
              class="min-w-0"
            >
              <p v-if="!one.saved" class="grid min-w-0 grid-cols-1 px-2.5 py-1.5 text-sm">
                <span class="text-muted">{{ when(one.time) }}</span>
                <span class="wrap-anywhere">{{
                  t(one.too_large ? 'chat.checkpointTooLarge' : 'chat.checkpointMissed')
                }}</span>
                <span class="truncate text-muted">{{ one.message }}</span>
              </p>
              <UButton
                v-else
                color="neutral"
                variant="ghost"
                block
                class="justify-start text-left"
                @click="choose(one.saved)"
              >
                <span class="grid min-w-0">
                  <span class="text-sm text-muted">
                    {{ when(one.time) }}
                    <template v-if="one.saved.before_restore">
                      · {{ t('chat.checkpointBeforeRestore') }}
                    </template>
                  </span>
                  <span class="truncate">{{ one.message }}</span>
                </span>
              </UButton>
            </li>
          </ul>
        </template>
      </div>
    </template>
  </UModal>
</template>
