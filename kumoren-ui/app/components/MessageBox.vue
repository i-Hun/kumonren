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

const files = computed(() => chat.attached[pathOf(address)] ?? [])
const empty = computed(() => text.value.trim() === '' && files.value.length === 0)
const picker = useTemplateRef<HTMLInputElement>('picker')

async function attach() {
  const input = picker.value!
  const picked = [...(input.files ?? [])]
  // So that the same file can be picked again.
  input.value = ''
  await chat.attach(address, picked)
}

async function send() {
  const [to, message, from] = [address, text.value, page.value]
  if (empty.value) return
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
    <ul v-if="files.length > 0" class="mb-3 flex flex-wrap gap-2" aria-label="Attached files">
      <li v-for="file in files" :key="file.id" class="min-w-0">
        <UButton
          color="neutral"
          variant="subtle"
          size="sm"
          trailing-icon="i-lucide-x"
          :aria-label="`Remove ${file.name}`"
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
      aria-label="Message"
      :placeholder="placeholder"
      :disabled="chat.busy === 'send'"
      :maxrows="8"
      autofocus
      @submit="send"
    >
      <template #footer>
        <input ref="picker" type="file" multiple class="hidden" @change="attach" />
        <UButton
          color="neutral"
          variant="ghost"
          icon="i-lucide-paperclip"
          aria-label="Attach files"
          :loading="chat.busy === 'attach'"
          :disabled="chat.busy !== null"
          @click="picker?.click()"
        />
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
          <!-- Not a submit: the form has none without words, and files may go alone. -->
          <UButton
            icon="i-lucide-arrow-up"
            aria-label="Send"
            :loading="chat.busy === 'send'"
            :disabled="chat.busy !== null || empty"
            @click="send"
          />
        </div>
      </template>
    </UChatPrompt>
  </div>
</template>
