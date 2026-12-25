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
  <section
    class="overflow-hidden rounded-[0.875rem] border border-asking-line"
    aria-labelledby="question-title"
  >
    <header class="flex items-center gap-2.5 bg-asking px-4 py-3 text-asking-ink">
      <UIcon name="i-lucide-circle-help" class="size-4.5 shrink-0" />
      <h2 id="question-title" class="text-[1.0625rem] font-semibold wrap-anywhere">
        {{ question.text }}
      </h2>
    </header>
    <div class="grid gap-3.5 p-4">
      <div class="flex flex-wrap gap-2.5">
        <UButton
          v-for="option in question.options"
          :key="option"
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
          class="flex-1"
        />
        <UButton type="submit" :disabled="chat.busy !== null || own.trim() === ''">Answer</UButton>
      </form>
      <p class="text-[0.8125rem] text-muted">
        Without an answer before
        <time :datetime="question.expires_at">{{ deadline }}</time>
        the agent goes on with “{{ question.default }}”.
      </p>
    </div>
  </section>
</template>
