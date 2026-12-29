<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'

const props = defineProps<{
  agentName: string
  personal: boolean
  comment: components['schemas']['TaskComment']
  busy: boolean
  act: (request: { comment: components['schemas']['TaskCommentChange'] }) => Promise<boolean>
}>()
const session = useSessionStore()
const draft = ref<string>()
const answer = ref('')
const removing = ref(false)
const name = computed(() => excerpt(props.comment.text))

async function save() {
  const text = draft.value
  if (!props.comment.can_edit || !text?.trim()) return
  const saved = await props.act({ comment: { action: 'edit', id: props.comment.id, text } })
  if (saved && draft.value === text) draft.value = undefined
}

async function respond() {
  const text = answer.value
  if (!props.comment.can_answer || !text.trim()) return
  const sent = await props.act({ comment: { action: 'answer', id: props.comment.id, text } })
  if (sent && answer.value === text) answer.value = ''
}
</script>

<template>
  <li class="space-y-2 py-3">
    <header class="flex flex-wrap items-center gap-x-3 gap-y-1 text-sm text-muted">
      <span class="flex min-w-0 items-center gap-2">
        <FaceMark :name="markName(comment.author, agentName, session.person)" size="xs" />
        <bdi class="font-semibold wrap-anywhere text-highlighted">{{
          comment.kind === 'agent' || comment.kind === 'question'
            ? t('boards.agentAuthor')
            : comment.author
        }}</bdi>
      </span>
      <span v-if="comment.kind === 'question'">{{ t('boards.question') }}</span>
      <span v-if="comment.kind === 'answer'">{{ t('boards.answer') }}</span>
      <time :datetime="comment.created_at">{{ dateTime(comment.created_at) }}</time>
      <span v-if="comment.edited">{{ t('boards.edited') }}</span>
      <span v-if="comment.kind === 'person'">
        {{ comment.read ? t('boards.read') : t('boards.unread') }}
      </span>
    </header>
    <AskingPanel
      v-if="comment.can_answer"
      icon="i-lucide-circle-help"
      :title="t('boards.agentWaiting')"
    >
      <p dir="auto" class="max-w-prose wrap-anywhere whitespace-pre-wrap">{{ comment.text }}</p>
      <form class="space-y-2" @submit.prevent="respond">
        <UFormField
          :label="t('boards.answer')"
          :hint="personal ? undefined : t('boards.teamVisible')"
        >
          <UTextarea v-model="answer" :aria-label="t('boards.answer')" class="w-full" />
        </UFormField>
        <UButton type="submit" :disabled="busy || !answer.trim()">{{
          t('boards.answerContinue')
        }}</UButton>
      </form>
    </AskingPanel>
    <form
      v-else-if="draft !== undefined && comment.can_edit"
      class="space-y-2"
      @submit.prevent="save"
    >
      <UTextarea v-model="draft" :aria-label="t('boards.editComment')" autofocus class="w-full" />
      <div class="flex flex-wrap gap-2">
        <UButton type="submit" :disabled="busy || !draft.trim()">{{
          t('boards.saveComment')
        }}</UButton>
        <UButton color="neutral" variant="outline" :disabled="busy" @click="draft = undefined">
          {{ t('boards.cancel') }}
        </UButton>
      </div>
    </form>
    <template v-else>
      <p dir="auto" class="max-w-prose wrap-anywhere whitespace-pre-wrap">{{ comment.text }}</p>
      <template v-if="answer">
        <p class="text-sm text-muted">{{ t('boards.questionClosed') }}</p>
        <UTextarea :model-value="answer" :aria-label="t('boards.answer')" readonly class="w-full" />
      </template>
      <div v-if="comment.can_edit" class="flex flex-wrap items-center gap-2">
        <template v-if="removing">
          <span class="text-sm">{{ t('boards.confirmDeleteComment') }}</span>
          <UButton
            color="error"
            :disabled="busy"
            @click="act({ comment: { action: 'delete', id: comment.id } })"
          >
            {{ t('boards.deleteForever') }}
          </UButton>
          <UButton color="neutral" variant="outline" :disabled="busy" @click="removing = false">
            {{ t('boards.cancel') }}
          </UButton>
        </template>
        <template v-else>
          <UButton
            color="neutral"
            variant="outline"
            size="xs"
            :aria-label="t('boards.editNamedComment', { name })"
            :disabled="busy"
            @click="draft = comment.text"
          >
            {{ t('boards.editComment') }}
          </UButton>
          <UButton
            color="error"
            variant="outline"
            size="xs"
            :aria-label="t('boards.deleteNamedComment', { name })"
            :disabled="busy"
            @click="removing = true"
          >
            {{ t('boards.deleteComment') }}
          </UButton>
        </template>
      </div>
    </template>
  </li>
</template>
