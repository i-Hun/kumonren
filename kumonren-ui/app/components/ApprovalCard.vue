<script setup lang="ts">
import type { Approval, Decision } from '~/types/chat'

const { approval, turnId } = defineProps<{ approval: Approval; turnId: string }>()

const chat = useChatStore()
const fields = computed(() => callFields(approval.arguments))
const title = computed(() =>
  approval.tool === 'call_tools' ? 'Allow these calls?' : `Allow ${approval.tool}?`,
)
function answer(decision: Decision) {
  void chat.answer({ turnId, id: approval.id, digest: approval.action_digest, decision })
}
</script>

<template>
  <AskingPanel :title="title" icon="i-lucide-hand">
    <dl
      v-if="fields"
      class="grid gap-x-4 text-sm sm:grid-cols-[minmax(0,max-content)_minmax(0,1fr)]"
    >
      <template v-for="field in fields" :key="field.name">
        <dt
          class="font-semibold wrap-anywhere whitespace-pre-wrap text-muted max-sm:mt-2"
          :class="field.label !== field.name && 'font-mono text-xs'"
          v-text="field.label"
        />
        <dd
          class="wrap-anywhere whitespace-pre-wrap text-highlighted"
          :class="field.written && 'font-mono text-xs'"
          v-text="field.value"
        />
      </template>
    </dl>
    <!-- As the hub sends it: read as JSON it could look like another call. -->
    <details v-if="fields">
      <summary class="cursor-pointer text-sm text-muted">Exact text of the call</summary>
      <pre class="mt-2 font-mono text-xs wrap-anywhere whitespace-pre-wrap">{{
        approval.arguments
      }}</pre>
    </details>
    <pre v-else class="font-mono text-xs wrap-anywhere whitespace-pre-wrap">{{
      approval.arguments
    }}</pre>
    <ErrorNote
      v-if="approval.earlier_outcome_unknown"
      quiet
      text="The outcome of an earlier call of this tool is unknown: it may have been sent."
    />
    <div class="flex flex-wrap items-center gap-x-4 gap-y-3">
      <p class="min-w-56 flex-1 text-sm text-muted">
        Your approval allows exactly this call, once. Answer before
        <time :datetime="approval.expires_at" class="whitespace-nowrap">{{
          dateTime(approval.expires_at)
        }}</time>.
      </p>
      <div class="flex gap-2 max-sm:w-full">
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
        <UButton
          class="justify-center max-sm:flex-1"
          :loading="chat.busy === 'approve'"
          :disabled="chat.busy !== null"
          @click="answer('approve')"
        >
          Approve
        </UButton>
      </div>
    </div>
  </AskingPanel>
</template>
