<script setup lang="ts">
import { useUnattended } from '~/composables/useUnattended'
import type { Address, Turn } from '~/types/chat'
import { chatCommands, commandOf, type ChatCommand } from '~/utils/chatCommands'
import { pathOf, teamConversationPath } from '~/utils/conversationApi'
import { t } from '~/utils/i18n'
import { microphoneBusy } from '~/utils/microphoneLease'
import { modelUnavailable } from '~/utils/outcome'

const {
  address,
  draft = undefined,
  turn = null,
  autofocus = true,
  scoped = false,
} = defineProps<{
  address: Address
  /** Where the unsent text is kept, if not by the address. */
  draft?: string
  /** The turn that goes on, if one does. */
  turn?: Turn | null
  placeholder: string
  autofocus?: boolean
  scoped?: boolean
}>()
const emit = defineEmits<{ sent: [to: Address] }>()

const chat = useChatStore()
const page = computed(() => draft ?? pathOf(address))
const text = computed({
  get: () => chat.drafts[page.value] ?? '',
  set: (value) => (chat.drafts[page.value] = value),
})
const canStop = computed(
  () =>
    (turn?.state === 'running' || turn?.state === 'waiting') &&
    (!turn.stall || turn.stall.controls.includes('stop')),
)
const paused = computed(() => turn?.state === 'waiting' && !!turn.stall)

const choosing = computed(() => draft !== undefined || chat.conversation?.messages.length === 0)
const unattended = useUnattended()
function loadSetting(headers: Record<string, string> = {}) {
  if (choosing.value) void chat.loadChatSetting(address.team, headers)
}
watch([choosing, () => address.team], () => loadSetting(unattended()))
useWhenSignedIn(() => loadSetting(unattended()))
const conflict = computed(() => (draft === undefined ? undefined : chat.conflict(pathOf(address))))
const conflicts = {
  other_model: () => t('chat.conflictModel'),
  removed: () => t('chat.conflictRemoved'),
  refused: () => t('chat.conflictRefused'),
}
const readOnly = computed(() => {
  if (choosing.value || !chat.conversation) return null
  const fixed = chat.conversation.model
  if (fixed === null) return t('chat.modelNeeded')
  if (chat.agents && !chat.agents.models.includes(fixed)) return modelUnavailable()
  return null
})
const model = computed(() =>
  choosing.value || chat.conversation ? chat.modelFor(address) : undefined,
)
const removed = computed(
  () =>
    choosing.value &&
    chat.agents &&
    chat.firstChoice(address) !== undefined &&
    model.value === undefined,
)
const showModel = computed(
  () =>
    !conflict.value &&
    (choosing.value || chat.conversation) &&
    chat.agents &&
    (chat.agents.models.length > 1 || removed.value || readOnly.value),
)
const problem = computed(() =>
  removed.value ? t('chat.modelRemoved') : (chat.actionProblem ?? readOnly.value),
)
const files = computed(() => chat.attached[pathOf(address)] ?? [])
const empty = computed(() => text.value.trim() === '' && files.value.length === 0)
const picker = useTemplateRef<HTMLInputElement>('picker')
const written = useTemplateRef('written')

function chooseModel(name: string) {
  if (!choosing.value) return chat.changeModel(name)
  if (removed.value) chat.clearActionProblem()
  chat.choices.set(pathOf(address), { name, explicit: true })
}

async function attach() {
  const input = picker.value!
  const picked = [...(input.files ?? [])]
  // So that the same file can be picked again.
  input.value = ''
  await chat.attach(address, picked)
}

/** Puts spoken words after what is written there already. */
function addWords(at: string, spoken: string) {
  const written = chat.drafts[at] ?? ''
  const space = written === '' || /\s$/.test(written) ? '' : ' '
  if (spoken.trim() !== '') chat.drafts[at] = written + space + spoken.trim()
}

const {
  possible: canDictate,
  state: dictating,
  problem: dictationProblem,
  start: record,
  stop: endRecording,
} = useDictation(() => page.value, addWords)

const {
  possible: canTalk,
  state: talking,
  status: talkStatus,
  problem: talkProblem,
  start: talk,
  end: endTalk,
} = useVoiceConversation({
  address: () => address,
  blocked: () => !!written.value?.blocked,
  keep: (to, spoken) => addWords(pathOf(to), spoken),
})

const voiceReady = () =>
  canTalk.value &&
  talking.value === 'off' &&
  draft === undefined &&
  !paused.value &&
  chat.busy === null &&
  dictating.value === 'idle' &&
  model.value !== undefined &&
  !conflict.value &&
  !written.value?.blocked
const wake = useWakePhrase({
  available: () => canTalk.value && draft === undefined && !!chat.conversation && !chat.missing,
  ready: voiceReady,
  page: () => pathOf(address),
  talking: () => talking.value !== 'off',
  talk,
  endTalk,
})
const { available: canWake, armed, label: wakeLabel, problem: wakeProblem } = wake
const voiceStatus = computed(
  () => talkStatus.value ?? (dictating.value === 'idle' ? wake.status.value : null),
)

/** What a command answered. It stays until the next one or another conversation. */
const reply = ref<'help' | 'compact' | 'noConversation' | null>(null)
watch(page, () => (reply.value = null))

/** The box without the sent words: what was written or spoken while they were on the way. */
function left(from: string, sent: string) {
  const now = chat.drafts[from] ?? ''
  return now.startsWith(sent) ? now.slice(sent.length).trimStart() : now
}

async function run(command: ChatCommand, from: string, typed: string) {
  reply.value = null
  chat.clearActionProblem()
  if (command === 'help') reply.value = 'help'
  else if (draft !== undefined) reply.value = 'noConversation'
  else if (command === 'undo') {
    const taken = await chat.undo()
    // The command gives way to the words that it took back. What was written
    // meanwhile stays below them.
    if (taken !== undefined)
      chat.drafts[from] = [taken, left(from, typed)].filter(Boolean).join('\n')
    return
  } else if (command === 'retry') {
    if (!(await chat.retry())) return
    emit('sent', address)
  } else if (command === 'compact') {
    if (!(await chat.compact())) return
    reply.value = 'compact'
  } else if (turn && canStop.value) await chat.stop(turn.turn_id)
  else return
  chat.drafts[from] = left(from, typed)
}

async function send() {
  const [to, message, from] = [address, text.value, page.value]
  const command = files.value.length === 0 ? commandOf(message) : undefined
  if (command) return run(command, from, message)
  if (empty.value || paused.value || written.value?.blocked) return
  reply.value = null
  if (!(await chat.send(to, message))) return
  chat.drafts[from] = left(from, message)
  emit('sent', to)
}
</script>

<template>
  <div>
    <ErrorNote
      v-if="chat.agentsProblem"
      :quiet="!choosing"
      class="mb-3"
      :title="t('chat.modelsFailed')"
      :text="chat.agentsProblem"
      :actions="[{ label: t('chat.readAgain'), onClick: chat.loadAgents }]"
    />
    <ErrorNote
      v-if="choosing && chat.settingProblem && !chat.firstChoice(address)"
      class="mb-3"
      :title="t('chat.settingFailed')"
      :text="chat.settingProblem"
      :actions="[{ label: t('chat.readAgain'), onClick: () => loadSetting() }]"
    />
    <ErrorNote
      v-if="conflict"
      class="mb-3"
      :text="conflicts[conflict]()"
      :actions="[
        {
          label: t('chat.checkConversation'),
          to:
            scoped && address.team
              ? teamConversationPath(address.team, address.name)
              : pathOf(address),
        },
        { label: t('chat.startNew'), onClick: () => chat.startNew(scoped ? address : undefined) },
      ]"
    />
    <ErrorNote v-else-if="problem" class="mb-3" :text="problem" />
    <ErrorNote v-if="dictationProblem" class="mb-3" :text="dictationProblem" />
    <ErrorNote v-if="talkProblem" class="mb-3" :title="t('chat.voiceEnded')" :text="talkProblem" />
    <ErrorNote v-if="wakeProblem" class="mb-3" :text="wakeProblem" />
    <p aria-live="polite" class="px-1 text-sm text-muted" :class="voiceStatus && 'mb-3'">
      {{ voiceStatus }}
    </p>
    <div v-if="reply" role="status" class="mb-3 text-sm text-muted">
      <dl v-if="reply === 'help'" class="grid grid-cols-[auto_minmax(0,1fr)] gap-x-4 gap-y-1">
        <template v-for="command in chatCommands" :key="command">
          <dt class="font-semibold text-highlighted">/{{ command }}</dt>
          <dd>{{ t(`chat.commands.${command}`) }}</dd>
        </template>
      </dl>
      <p v-else>{{ t(`chat.commands.${reply}Reply`) }}</p>
    </div>
    <ul
      v-if="files.length > 0"
      class="mb-3 flex flex-wrap gap-2"
      :aria-label="t('chat.attachedFiles')"
    >
      <li v-for="file in files" :key="file.id" class="min-w-0">
        <UButton
          color="neutral"
          variant="outline"
          size="sm"
          trailing-icon="i-lucide-x"
          :aria-label="t('chat.removeFile', { name: file.name })"
          :disabled="chat.busy !== null"
          @click="chat.detach(address, file.id)"
        >
          {{ file.name }}
        </UButton>
      </li>
    </ul>
    <UChatPrompt
      v-model="text"
      variant="outline"
      class="message-box"
      :aria-label="t('chat.message')"
      :placeholder="paused ? t('chat.turnPaused') : placeholder"
      :disabled="chat.busy === 'send' || paused"
      :maxrows="8"
      :ui="{ footer: 'flex-wrap' }"
      :autofocus="autofocus"
      @submit="send"
    >
      <template #footer>
        <input ref="picker" type="file" multiple class="hidden" @change="attach" />
        <UButton
          v-if="!paused"
          color="neutral"
          variant="ghost"
          icon="i-lucide-paperclip"
          :aria-label="t('chat.attach')"
          :loading="chat.busy === 'attach'"
          :disabled="chat.busy !== null || !!readOnly || !!conflict"
          @click="picker?.click()"
        />
        <UButton
          v-if="canDictate && talking === 'off' && (!paused || dictating === 'recording')"
          :color="dictating === 'recording' ? 'primary' : 'neutral'"
          variant="ghost"
          :icon="dictating === 'recording' ? 'i-lucide-square' : 'i-lucide-mic'"
          :aria-label="dictating === 'recording' ? t('chat.stopRecording') : t('chat.dictate')"
          :loading="dictating === 'starting' || dictating === 'writing'"
          :disabled="
            dictating !== 'recording' &&
            (microphoneBusy || chat.busy !== null || !!readOnly || !!conflict)
          "
          @click="dictating === 'recording' ? endRecording() : record()"
        >
          <template v-if="dictating === 'recording'">{{ t('chat.recording') }}</template>
        </UButton>
        <!-- Only in a conversation that is there: the first message opens its page. -->
        <UButton
          v-if="canTalk && draft === undefined && (talking !== 'off' || !paused)"
          :color="talking === 'off' ? 'neutral' : 'primary'"
          variant="ghost"
          :icon="talking === 'off' ? 'i-lucide-audio-lines' : 'i-lucide-square'"
          :aria-label="talking === 'off' ? t('chat.voiceStart') : t('chat.voiceEnd')"
          :disabled="talking === 'off' && (microphoneBusy || !voiceReady())"
          @click="talking === 'off' ? wake.startTalk() : endTalk()"
        >
          <template v-if="talking !== 'off'">{{ t('chat.voiceEnd') }}</template>
        </UButton>
        <UButton
          v-if="armed || (canWake && talking === 'off' && !paused)"
          color="neutral"
          variant="outline"
          size="sm"
          :icon="armed ? 'i-lucide-square' : 'i-lucide-mic'"
          :aria-label="armed ? t('chat.wakeStop') : wakeLabel"
          :disabled="!armed && (microphoneBusy || !voiceReady())"
          @click="armed ? wake.disarm() : wake.arm()"
        >
          {{ armed ? t('chat.wakeStop') : wakeLabel }}
        </UButton>
        <slot />
        <WrittenAgentChoice
          v-if="draft !== undefined || chat.conversation?.messages.length"
          ref="written"
          :address="address"
          :started="!choosing"
        />
        <USelect
          v-if="showModel && chat.agents"
          :model-value="model"
          :items="chat.agents.models"
          :aria-label="t('chat.model')"
          aria-required="true"
          :placeholder="t('chat.chooseModel')"
          variant="ghost"
          color="neutral"
          class="max-w-full min-w-0"
          :disabled="chat.busy !== null || !!turn"
          @update:model-value="chooseModel"
        />
        <span v-if="turn && (showModel || written?.available)" class="text-sm text-muted">
          {{ t('chat.changeAfterTurn') }}
        </span>
        <div class="ml-auto flex items-center gap-2.5">
          <UButton
            v-if="turn && canStop"
            color="neutral"
            variant="outline"
            icon="i-lucide-square"
            :loading="chat.busy === 'stop'"
            :disabled="chat.busy !== null"
            @click="chat.stop(turn.turn_id)"
          >
            {{ t('chat.stop') }}
          </UButton>
          <!-- Not a submit: the form has none without words, and files may go alone. -->
          <UButton
            v-if="!paused"
            icon="i-lucide-arrow-up"
            :aria-label="t('chat.send')"
            :loading="chat.busy === 'send'"
            :disabled="
              chat.busy !== null || empty || !!readOnly || model === undefined || written?.blocked
            "
            @click="send"
          />
        </div>
      </template>
    </UChatPrompt>
  </div>
</template>
