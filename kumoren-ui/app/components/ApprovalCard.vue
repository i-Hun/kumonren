<script setup lang="ts">
import type { Approval, Decision } from '~/types/chat'
import { readArguments } from '~/utils/callArguments'

const { approval, turnId } = defineProps<{ approval: Approval; turnId: string }>()

const chat = useChatStore()
const fields = computed(() => readArguments(approval.arguments))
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
        Allow {{ approval.tool }}?
      </h2>
    </header>
    <div class="grid gap-3.5 p-4">
      <dl v-if="fields" class="grid gap-1.5">
        <template v-for="[name, value] in fields" :key="name">
          <dt class="text-muted">{{ name }}</dt>
          <dd
            class="rounded-lg bg-elevated px-3.5 py-3 wrap-anywhere whitespace-pre-wrap"
            v-text="value"
          />
        </template>
      </dl>
      <details :open="!fields">
        <summary class="cursor-pointer text-sm text-muted">Exact arguments</summary>
        <pre
          class="mt-2 rounded-lg bg-elevated px-3.5 py-3 text-[0.8125rem] wrap-anywhere whitespace-pre-wrap"
          >{{ approval.arguments }}</pre>
      </details>
      <p v-if="approval.earlier_outcome_unknown" class="font-semibold text-error">
        The outcome of an earlier call of this tool is unknown: it may have been sent.
      </p>
      <p class="text-[0.8125rem] text-muted">
        Your approval allows exactly this call, once. Answer before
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
