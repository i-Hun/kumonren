<script setup lang="ts">
import type { Address, Turn } from '~/types/chat'
import { pathOf } from '~/utils/conversationApi'

const {
  address,
  draft = undefined,
  turn = null,
} = defineProps<{
  address: Address
  /** Where the unsent text is kept, if not by the address. */
  draft?: string
  /** The turn that goes on, if one does. */
  turn?: Turn | null
  placeholder: string
}>()
const emit = defineEmits<{ sent: [to: Address] }>()

const chat = useChatStore()
const page = computed(() => draft ?? pathOf(address))
const text = computed({
  get: () => chat.drafts[page.value] ?? '',
  set: (value) => (chat.drafts[page.value] = value),
})
const canStop = computed(() => turn?.state === 'running' || turn?.state === 'waiting')

async function send() {
  const [to, message, from] = [address, text.value, page.value]
  if (message.trim() === '') return
  if (!(await chat.send(to, message))) return
  chat.drafts[from] = ''
  emit('sent', to)
}
</script>

<template>
  <div>
    <UAlert
      v-if="chat.actionProblem"
      role="alert"
      color="error"
      variant="subtle"
      class="mb-3"
      :description="chat.actionProblem"
    />
    <UChatPrompt
      v-model="text"
      variant="outline"
      aria-label="Message"
      :placeholder="placeholder"
      :disabled="chat.busy === 'send'"
      :maxrows="8"
      autofocus
      @submit="send"
    >
      <template #footer>
        <slot />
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
            Stop
          </UButton>
          <UButton
            type="submit"
            icon="i-lucide-arrow-up"
            aria-label="Send"
            :loading="chat.busy === 'send'"
            :disabled="chat.busy !== null || text.trim() === ''"
          />
        </div>
      </template>
    </UChatPrompt>
  </div>
</template>
