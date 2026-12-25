<script setup lang="ts">
import type { Approval, Decision } from '~/types/chat'

const { approval, turnId } = defineProps<{ approval: Approval; turnId: string }>()

const chat = useChatStore()
const title = computed(() =>
  approval.tool === 'call_tools' ? 'Allow these calls?' : `Allow ${approval.tool}?`,
)
const deadline = computed(() =>
  new Date(approval.expires_at).toLocaleString(undefined, {
    dateStyle: 'medium',
    timeStyle: 'short',
  }),
)

function answer(decision: Decision) {
  void chat.answer({ turnId, id: approval.id, digest: approval.action_digest, decision })
}
</script>

<template>
  <AskingPanel :title="title" icon="i-lucide-hand">
    <!-- As the hub sends it: read as JSON it could look like another call. -->
    <pre class="rounded-md bg-elevated p-3 text-sm wrap-anywhere whitespace-pre-wrap">{{
      approval.arguments
    }}</pre>
    <ErrorNote
      v-if="approval.earlier_outcome_unknown"
      quiet
      text="The outcome of an earlier call of this tool is unknown: it may have been sent."
    />
    <p class="text-sm text-muted">
      Your approval allows exactly what is shown here, once. Answer before
      <time :datetime="approval.expires_at">{{ deadline }}</time>.
    </p>
    <div class="flex flex-wrap gap-2.5">
      <UButton
        class="justify-center max-sm:flex-1"
        :loading="chat.busy === 'approve'"
        :disabled="chat.busy !== null"
        @click="answer('approve')"
      >
        Approve
      </UButton>
      <UButton
        color="neutral"
        variant="outline"
        class="justify-center max-sm:flex-1"
        :loading="chat.busy === 'deny'"
        :disabled="chat.busy !== null"
        @click="answer('deny')"
      >
        Deny
      </UButton>
    </div>
  </AskingPanel>
</template>
