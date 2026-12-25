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
  <section
    class="overflow-hidden rounded-[0.875rem] border border-asking-line"
    aria-labelledby="approval-title"
  >
    <header class="flex items-center gap-2.5 bg-asking px-4 py-3 text-asking-ink">
      <UIcon name="i-lucide-hand" class="size-4.5 shrink-0" />
      <h2 id="approval-title" class="text-[1.0625rem] font-semibold wrap-anywhere">
        {{ title }}
      </h2>
    </header>
    <div class="grid gap-3.5 p-4">
      <!-- As the hub sends it: read as JSON it could look like another call. -->
      <pre
        class="rounded-lg bg-elevated px-3.5 py-3 text-[0.8125rem] wrap-anywhere whitespace-pre-wrap"
        >{{ approval.arguments }}</pre>
      <p v-if="approval.earlier_outcome_unknown" class="font-semibold text-error">
        The outcome of an earlier call of this tool is unknown: it may have been sent.
      </p>
      <p class="text-[0.8125rem] text-muted">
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
          color="error"
          variant="outline"
          class="justify-center max-sm:flex-1"
          :loading="chat.busy === 'deny'"
          :disabled="chat.busy !== null"
          @click="answer('deny')"
        >
          Deny
        </UButton>
      </div>
    </div>
  </section>
</template>
