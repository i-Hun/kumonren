<script setup lang="ts">
import { t } from '~/utils/i18n'
import TaskComment from '~/components/TaskComment.vue'
import type { components } from '~/types/api'

type Comment = components['schemas']['TaskComment']
const props = defineProps<{ board: BoardAdapter; task: string; comments: Comment[] }>()
const emit = defineEmits<{ answered: [] }>()
const { act, busy, problem } = useTaskAction(
  props.board,
  () => props.task,
  () => emit('answered'),
)
const draft = ref('')

async function add() {
  const text = draft.value
  if (!text.trim()) return
  const added = await act({ comment: { action: 'add', text } })
  if (added && draft.value === text) draft.value = ''
}
</script>

<template>
  <PageSection :title="t('boards.comments')">
    <ol class="divide-y divide-default" aria-live="polite">
      <li v-if="!comments.length" class="text-sm text-muted">{{ t('boards.noComments') }}</li>
      <TaskComment
        v-for="comment in comments"
        :key="comment.id"
        :agent-name="board.agentName"
        :personal="board.personal"
        :comment="comment"
        :busy="busy"
        :act="act"
      />
    </ol>
    <ErrorNote v-if="problem" :text="problem()" />
    <form class="space-y-2" @submit.prevent="add">
      <UTextarea
        v-model="draft"
        :aria-label="t('boards.comment')"
        :placeholder="board.personal ? t('personalBoard.writeComment') : t('boards.writeComment')"
        class="w-full"
      />
      <UButton type="submit" color="neutral" variant="outline" :disabled="busy || !draft.trim()">
        {{ t('boards.addComment') }}
      </UButton>
    </form>
  </PageSection>
</template>
