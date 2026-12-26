<script setup lang="ts">
import type { Question } from '~/types/chat'

const { question, turnId } = defineProps<{ question: Question; turnId: string }>()

const chat = useChatStore()
const own = ref('')
const deadline = computed(() =>
  new Date(question.expires_at).toLocaleString(undefined, {
    dateStyle: 'medium',
    timeStyle: 'short',
  }),
)

function answer(text: string) {
  void chat.answerQuestion({ turnId, id: question.id, answer: text })
}
</script>

<template>
  <AskingPanel :title="question.text" icon="i-lucide-circle-help">
    <div class="flex flex-wrap gap-2.5">
      <UButton
        v-for="option in question.options"
        :key="option"
        color="neutral"
        variant="outline"
        class="justify-center wrap-anywhere max-sm:flex-1"
        :disabled="chat.busy !== null"
        @click="answer(option)"
      >
        {{ option }}
      </UButton>
    </div>
    <form class="flex gap-2.5" @submit.prevent="answer(own)">
      <UInput
        v-model="own"
        aria-label="Your own answer"
        placeholder="Your own answer"
        maxlength="2000"
        required
        class="min-w-0 flex-1"
      />
      <UButton type="submit" :disabled="chat.busy !== null || own.trim() === ''">Answer</UButton>
    </form>
    <p class="text-sm text-muted">
      Without an answer before
      <time :datetime="question.expires_at">{{ deadline }}</time>
      the agent goes on with “{{ question.default }}”.
    </p>
  </AskingPanel>
</template>
