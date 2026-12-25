<script setup lang="ts">
import type { Address, Message } from '~/types/chat'
import { splitMessage } from '~/utils/attached'

const { address } = defineProps<{ address: Address }>()

const chat = useChatStore()
const conversations = useConversationsStore()
const agents = useAgents()
const model = computed(() => (chat.conversation ? chat.modelFor(address) : undefined))
const session = useSessionStore()
const messages = computed(() =>
  (chat.conversation?.messages ?? []).map((message) => ({
    ...message,
    ...splitMessage(message.text),
    given: chat.files.filter(({ turn_id }) => turn_id && turn_id === message.turn?.turn_id),
  })),
)
const title = computed(() => {
  const listed = conversations.titleOf(address)
  if (listed !== null) return listed
  const first = messages.value[0]
  return first?.text || first?.files[0]?.name || 'Conversation'
})
const nothing = { settled_micro: 0, held_micro: 0 }

onMounted(() => void chat.open(address))
onBeforeUnmount(chat.close)
// Nothing is read while nobody is signed in. Afterwards, or when somebody else
// has signed in from another tab, the store has nothing of it any more.
watch(
  () => session.person?.id,
  (id) => {
    if (id === undefined) chat.close()
    else void chat.open(address)
  },
)
useHead({ title: () => `${title.value.slice(0, 80)} · Kumonren` })

/** A message without a turn of its own waits or corrects the turn before it. */
function note(message: Message): string {
  if (message.correction_read === null) return 'Queued: the agent takes it after this turn.'
  return message.correction_read
    ? 'The agent has read this.'
    : 'The agent will read this before its next step.'
}

const scroller = useTemplateRef<HTMLElement>('scroller')
let atEnd = true

function watchScroll() {
  const { scrollTop, clientHeight, scrollHeight } = scroller.value!
  atEnd = scrollHeight - scrollTop - clientHeight < 80
}

// Follows the reply, unless the person has scrolled up to read.
watch(
  [() => chat.conversation, () => chat.files, () => chat.liveText],
  () => {
    if (atEnd && scroller.value) scroller.value.scrollTop = scroller.value.scrollHeight
  },
  { flush: 'post' },
)
</script>

<template>
  <PageFrame :title="title">
    <div
      ref="scroller"
      class="overflow-y-auto px-4 py-5 md:px-6 md:pt-7 md:pb-10"
      tabindex="0"
      role="region"
      :aria-label="title"
      @scroll.passive="watchScroll"
    >
      <div class="mx-auto grid max-w-[46rem] min-w-0 gap-5">
        <UAlert
          v-if="chat.readProblem"
          role="alert"
          color="error"
          variant="subtle"
          title="This page may be out of date"
          :description="chat.readProblem"
          :actions="[{ label: 'Read again', onClick: () => void chat.refresh() }]"
        />
        <template v-if="chat.missing">
          <h2 class="text-xl font-semibold text-highlighted">There is no such conversation</h2>
          <div><UButton to="/">New conversation</UButton></div>
        </template>
        <p v-else-if="!chat.conversation && !chat.readProblem" class="text-muted">Loading…</p>
        <template v-for="message in messages" :key="message.sequence">
          <UChatMessage
            :id="String(message.sequence)"
            role="user"
            side="right"
            variant="soft"
            :parts="[{ type: 'text', text: message.text }]"
            :ui="{
              container: 'pb-0',
              content: 'max-w-[36rem] rounded-2xl rounded-br-sm bg-tint px-4 py-3 text-default',
            }"
          >
            <template #content>
              <p
                v-if="message.text"
                class="wrap-anywhere whitespace-pre-wrap"
                v-text="message.text"
              />
              <FileLinks
                v-if="message.files.length > 0"
                class="not-first:mt-2"
                label="Files of the message"
                :address="address"
                :files="message.files"
              />
            </template>
          </UChatMessage>
          <p v-if="!message.turn" class="justify-self-end text-[0.8125rem] text-muted">
            {{ note(message) }}
          </p>
          <TurnView
            v-else
            :turn="message.turn"
            :model="chat.conversation?.model"
            :live-text="message.turn.turn_id === chat.liveTurn?.turn_id ? chat.liveText : ''"
          />
          <FileLinks
            v-if="message.given.length > 0"
            label="Files from the agent"
            :address="address"
            :files="message.given"
          />
        </template>
      </div>
    </div>
    <footer v-if="!chat.missing" class="px-3 pt-3 pb-2.5 md:px-6">
      <div class="mx-auto max-w-[46rem]">
        <MessageBox
          :address="address"
          :turn="chat.liveTurn"
          :placeholder="chat.liveTurn ? 'Add a correction' : 'Ask a follow-up'"
          @sent="atEnd = true"
        />
        <StatusLine
          :turn="chat.liveTurn"
          :model="chat.conversation?.model ?? model ?? ''"
          :profile="agents && model === agents.model ? agents.profile : ''"
          :cost="chat.conversation?.cost ?? nothing"
          :connected="chat.connected"
        />
      </div>
    </footer>
  </PageFrame>
</template>
