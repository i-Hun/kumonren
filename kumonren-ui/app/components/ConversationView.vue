<script setup lang="ts">
import BranchConversation from '~/components/BranchConversation.vue'
import { provideUnattended } from '~/composables/useUnattended'
import type { Address, Message } from '~/types/chat'
import { splitMessage } from '~/utils/attached'
import { pathOf, type BranchPoint } from '~/utils/conversationApi'
import { t } from '~/utils/i18n'
import { teamPath } from '~/utils/teamSpace'

const { address } = defineProps<{ address: Address }>()

const route = useRoute()
const chat = useChatStore()
const conversations = useConversationsStore()
const agents = useAgents()
const model = computed(() => (chat.conversation ? chat.modelFor(address) : undefined))
const session = useSessionStore()
// The store may still hold the conversation of the page before.
provideUnattended(() => !!chat.visit?.unattended && pathOf(chat.visit.address) === pathOf(address))
/** Where a shared conversation is written. Here it can only be read. */
const channel = computed(() => chat.conversation?.channel ?? null)
const messages = computed(() =>
  (chat.conversation?.messages ?? [])
    .filter((message) => !message.undone)
    .map((message) => {
      const { text, files } =
        message.copied_answer === undefined
          ? splitMessage(message.text)
          : { text: message.text, files: [] }
      return {
        ...message,
        text,
        files,
        canBranch:
          channel.value === null &&
          Boolean(text.trim() || files.length || message.copied_attachment),
        canCancel: channel.value === null && message.waiting && message.copied_answer === undefined,
        moves: chat.moves.get(message.sequence),
        anchor: message.turn ? `turn-${message.turn.turn_id}` : undefined,
        given: chat.files.filter(({ turn_id }) => turn_id && turn_id === message.turn?.turn_id),
      }
    }),
)
const replies = computed(() => {
  const at = new Map<number, (typeof messages.value)[number][]>()
  for (const message of messages.value) {
    if (!message.turn && message.copied_answer == null && !message.given.length) continue
    const sequence = message.answer_at ?? message.sequence
    const existing = at.get(sequence)
    if (existing) existing.push(message)
    else at.set(sequence, [message])
  }
  return at
})
const branchPoint = shallowRef<BranchPoint>()
const branching = ref(false)
let branchTrigger: HTMLElement | null = null

function chooseBranch(event: Event, sequence: number, from: BranchPoint['from']) {
  branchTrigger = event.currentTarget as HTMLElement
  branchPoint.value = { sequence, from }
  branching.value = true
}

function closeBranch(event: Event) {
  event.preventDefault()
  if (branchTrigger?.isConnected) branchTrigger.focus()
  else scroller.value?.focus()
  branchTrigger = null
}

const title = computed(() => {
  const listed = conversations.titleOf(address)
  if (listed !== null) return listed
  const first = messages.value[0]
  return first?.text || first?.files[0]?.name || t('chat.conversation')
})
const nothing = { settled_micro: 0, held_micro: 0 }
const base = computed(() =>
  address.team === null ? t('chat.personalAgent') : t('chat.team', { team: address.team }),
)
/** The written agent of the conversation, by the last part of `scope/name`. */
const written = computed(() => chat.conversation?.agent?.split('/').at(-1))
const agent = computed(() => written.value ?? base.value)
const fixed = computed(() => chat.conversation?.model ?? model.value ?? '')
const profile = computed(() =>
  agents.value && model.value === agents.value.model ? agents.value.profile : '',
)
const person = computed(() => session.person?.name ?? t('chat.you'))

/** The turns that had failed before the person came: their errors do not interrupt. */
const past = shallowRef<Set<string> | null>(null)
onMounted(() => {
  void chat.open(address)
  // Only now: until here the store may hold the conversation of the page before.
  watch(
    () => chat.conversation,
    (read) => {
      if (!read || past.value) return
      past.value = new Set(
        read.messages.flatMap(({ turn }) => (turn?.state === 'failed' ? [turn.turn_id] : [])),
      )
    },
    { immediate: true, flush: 'sync' },
  )
})
watch(
  () => pathOf(address),
  () => (past.value = null),
)
onBeforeUnmount(chat.close)
// Nothing is read while nobody is signed in. Afterwards, or when somebody else
// has signed in from another tab, the store has nothing of it any more.
watch(
  () => session.person?.id,
  (id) => {
    past.value = null
    if (id === undefined) chat.close()
    else void chat.open(address)
  },
)
useHead({ title: () => `${title.value.slice(0, 80)} · Kumonren` })

function note(message: Message): string {
  if (message.cancelled) return t('chat.cancelled')
  if (message.correction_read === null) return t('chat.queued')
  return message.correction_read ? t('chat.read') : t('chat.willRead')
}

const scroller = useTemplateRef<HTMLElement>('scroller')
const linked = computed(() => route.hash.startsWith('#turn-') || /^#\d+$/.test(route.hash))
let linkedTop: number | undefined
let atEnd = true

function watchScroll() {
  // A scroll event can still arrive after the component is gone.
  if (!scroller.value) return
  const { scrollTop, clientHeight, scrollHeight } = scroller.value
  // Scrolling to a link near the bottom is not a request to follow live replies.
  if (scrollTop === linkedTop) return
  linkedTop = undefined
  atEnd = scrollHeight - scrollTop - clientHeight < 80
}

// A link may arrive before the messages or point elsewhere in the open conversation.
// Later readings and live replies must not take the person away from that turn or message.
watch(
  [() => chat.conversation, () => route.hash, () => chat.files, () => chat.liveText],
  ([conversation, hash], [before, previous]) => {
    if (conversation && (!before || hash !== previous)) {
      const target = linked.value && document.getElementById(hash.slice(1))
      if (target && scroller.value?.contains(target)) {
        atEnd = false
        target.focus({ preventScroll: true })
        target.scrollIntoView({ block: hash.startsWith('#turn-') ? 'start' : 'center' })
        linkedTop = scroller.value.scrollTop
        return
      }
      linkedTop = undefined
      atEnd = true
    }
    if (atEnd && scroller.value) scroller.value.scrollTop = scroller.value.scrollHeight
  },
  { flush: 'post' },
)
</script>

<template>
  <PageFrame :title="title">
    <template #action>
      <SandboxDiagnostics v-if="address.team === null && chat.conversation" />
      <SandboxCheckpoints
        v-if="address.team === null && chat.conversation"
        :conversation="address.name"
      />
    </template>
    <template #below>
      <p class="flex min-w-0 flex-wrap items-center gap-x-2 text-sm">
        <FaceMark :name="agent" size="xs" />
        <span class="font-semibold text-highlighted">{{ agent }}</span>
        <span v-if="written" class="wrap-anywhere text-muted">{{ base }}</span>
        <span v-if="fixed" class="wrap-anywhere text-muted">{{ fixed }}</span>
        <span v-if="profile" class="text-muted max-sm:hidden">{{
          t('chat.profile', { profile })
        }}</span>
      </p>
      <StatusLine
        :turn="chat.liveTurn"
        :steps="chat.liveTurn ? chat.steps[chat.liveTurn.turn_id] : undefined"
        :cost="chat.conversation?.cost ?? nothing"
        :connected="chat.connected"
      />
    </template>
    <div
      ref="scroller"
      class="overflow-y-auto px-4 py-5 md:px-8"
      tabindex="0"
      role="region"
      :aria-label="title"
      @scroll.passive="watchScroll"
    >
      <div class="grid max-w-talk min-w-0 grid-cols-1 gap-4">
        <ErrorNote
          v-if="chat.readProblem"
          :title="t('chat.outdated')"
          :text="chat.readProblem"
          :actions="[{ label: t('chat.readAgain'), onClick: () => void chat.refresh() }]"
        />
        <ChatNotSent v-if="address.team === null" :conversation="address.name" />
        <template v-if="chat.missing">
          <h2 class="text-lg font-semibold text-highlighted">
            {{ t('chat.missingConversation') }}
          </h2>
          <div>
            <UButton :to="address.team ? teamPath(address.team, 'conversations/new') : '/'">
              {{ t('chat.newConversation') }}
            </UButton>
          </div>
        </template>
        <p v-else-if="!chat.conversation && !chat.readProblem" class="text-muted">
          {{ t('chat.loading') }}
        </p>
        <div
          v-for="message in messages"
          :id="message.answer_at === undefined ? message.anchor : undefined"
          :key="message.sequence"
          :tabindex="message.anchor && message.answer_at === undefined ? -1 : undefined"
          class="grid scroll-mt-5 grid-cols-1 gap-4"
          :class="
            message.anchor &&
            message.answer_at === undefined &&
            route.hash === `#${message.anchor}` &&
            'relative -mx-3 rounded-lg bg-selected px-3 py-2 before:absolute before:inset-y-0 before:left-0 before:w-0.75 before:bg-lead'
          "
        >
          <article
            v-if="message.copied_answer === undefined || message.text || message.copied_attachment"
            :id="String(message.sequence)"
            tabindex="-1"
            :aria-current="route.hash === `#${message.sequence}` ? 'location' : undefined"
            class="grid grid-cols-[1.75rem_minmax(0,1fr)] gap-x-3 aria-[current=location]:border-l-3 aria-[current=location]:border-lead aria-[current=location]:bg-selected"
          >
            <FaceMark :name="person" size="sm" />
            <div class="grid min-w-0 grid-cols-1 gap-1.5">
              <p class="flex min-h-7 items-center font-semibold text-highlighted">{{ person }}</p>
              <p
                v-if="message.text"
                class="max-w-prose wrap-anywhere whitespace-pre-wrap"
                v-text="message.text"
              />
              <p v-if="message.copied_attachment" class="text-sm text-muted">
                {{ t('chat.copiedAttachment') }}
              </p>
              <FileLinks
                v-if="message.files.length > 0"
                :label="t('chat.messageFiles')"
                :address="address"
                :files="message.files"
              />
              <p
                v-if="!message.turn && message.copied_answer === undefined"
                class="text-sm text-muted"
              >
                {{ note(message) }}
              </p>
              <div v-if="message.canBranch || message.canCancel" class="flex flex-wrap gap-1">
                <UButton
                  v-if="message.canBranch"
                  color="neutral"
                  variant="ghost"
                  size="sm"
                  icon="i-lucide-git-branch"
                  @click="chooseBranch($event, message.sequence, 'user')"
                >
                  {{ t('chat.branchMessage') }}
                </UButton>
                <template v-if="message.canCancel">
                  <UButton
                    color="neutral"
                    variant="ghost"
                    size="sm"
                    :disabled="chat.busy !== null"
                    @click="chat.cancel(message.sequence)"
                  >
                    {{ t('chat.cancelMessage') }}
                  </UButton>
                  <UButton
                    v-for="(_, direction) in message.moves"
                    :key="direction"
                    color="neutral"
                    variant="ghost"
                    size="sm"
                    :disabled="chat.busy !== null"
                    @click="chat.move(message.sequence, direction)"
                  >
                    {{ direction === 'up' ? t('chat.moveUp') : t('chat.moveDown') }}
                  </UButton>
                </template>
              </div>
            </div>
          </article>
          <div
            v-for="reply in replies.get(message.sequence)"
            :id="reply.answer_at === undefined ? undefined : reply.anchor"
            :key="reply.sequence"
            :tabindex="reply.answer_at === undefined ? undefined : -1"
            class="grid scroll-mt-5 grid-cols-[1.75rem_minmax(0,1fr)] gap-x-3"
            :class="
              reply.answer_at !== undefined &&
              route.hash === `#${reply.anchor}` &&
              'relative -mx-3 rounded-lg bg-selected px-3 py-2 before:absolute before:inset-y-0 before:left-0 before:w-0.75 before:bg-lead'
            "
          >
            <FaceMark :name="agent" size="sm" />
            <div class="grid min-w-0 grid-cols-1 gap-2">
              <p class="flex min-h-7 items-center font-semibold text-highlighted">{{ agent }}</p>
              <TurnView
                v-if="reply.turn"
                :turn="reply.turn"
                :steps="chat.steps[reply.turn.turn_id]"
                :model="reply.turn === chat.liveTurn ? chat.conversation?.model : null"
                :live-text="reply.turn.turn_id === chat.liveTurn?.turn_id ? chat.liveText : ''"
                :past="past?.has(reply.turn.turn_id)"
                :team="address.team"
              />
              <AnswerText v-else-if="reply.copied_answer != null" :answer="reply.copied_answer" />
              <FileLinks
                v-if="reply.given.length > 0"
                :label="t('chat.agentFiles')"
                :address="address"
                :files="reply.given"
              />
              <div
                v-if="
                  channel === null && (reply.copied_answer != null || reply.turn?.state === 'done')
                "
              >
                <UButton
                  color="neutral"
                  variant="ghost"
                  size="sm"
                  icon="i-lucide-git-branch"
                  @click="chooseBranch($event, reply.sequence, 'assistant')"
                >
                  {{ t('chat.branchReply') }}
                </UButton>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
    <footer v-if="!chat.missing" class="px-3 pb-3 md:px-8 md:pb-5">
      <div class="max-w-talk">
        <div v-if="channel !== null" role="note" class="flex flex-wrap items-center gap-3">
          <p class="min-w-0 flex-1 wrap-anywhere text-sm text-muted">
            {{ t('chat.sharedReadOnly', { channel }) }}
          </p>
          <UButton
            v-if="chat.liveTurn"
            color="neutral"
            variant="subtle"
            :loading="chat.busy === 'stop'"
            :disabled="chat.busy !== null"
            @click="chat.stop(chat.liveTurn.turn_id)"
          >
            {{ t('chat.stop') }}
          </UButton>
        </div>
        <MessageBox
          v-else
          :address="address"
          :turn="chat.liveTurn"
          :autofocus="!linked"
          :placeholder="chat.liveTurn ? t('chat.correction') : t('chat.followUp')"
          @sent="atEnd = true"
        >
          <AutonomyPick
            v-if="address.team === null && chat.conversation?.messages.length"
            :key="address.name"
            :name="address.name"
            :turn="chat.liveTurn?.state"
          />
          <MachinePick
            v-if="address.team === null && chat.conversation?.messages.length"
            :key="address.name"
            :name="address.name"
          />
        </MessageBox>
      </div>
    </footer>
    <BranchConversation
      v-if="branchPoint"
      v-model:open="branching"
      :address="address"
      :point="branchPoint"
      @closed="closeBranch"
    />
  </PageFrame>
</template>
