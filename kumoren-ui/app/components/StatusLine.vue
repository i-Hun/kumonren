<script setup lang="ts">
import type { Cost, Turn } from '~/types/chat'
import { costText } from '~/utils/money'
import { clock, doingNow } from '~/utils/turnState'

const { turn = null, connected = true } = defineProps<{
  turn?: Turn | null
  cost: Cost
  connected?: boolean
}>()

const words = { running: 'Working', waiting: 'Waiting for your answer', stopping: 'Stopping' }
const state = computed(() => {
  if (turn?.state !== 'running' && turn?.state !== 'waiting' && turn?.state !== 'stopping') {
    return 'Ready'
  }
  const looks = turn.state === 'waiting' && turn.looks_again_at
  const word = looks ? 'Waiting for its next look' : words[turn.state]
  return connected ? word : `${word}. Connection lost, trying again`
})
/** The agent waits for this person, and not for a time. */
const asking = computed(() => turn?.state === 'waiting' && !turn.looks_again_at)
const doing = computed(() => {
  if (turn?.state === 'running') return doingNow(turn)
  if (turn?.state === 'waiting' && turn.approval) {
    return `${turn.approval.tool}, until ${clock(turn.approval.expires_at)}`
  }
  return ''
})
const icon = computed(() => {
  if (asking.value) return 'i-lucide-hand'
  if (state.value === 'Ready') return 'i-lucide-circle-check'
  return 'i-lucide-loader-circle'
})
</script>

<template>
  <div class="flex min-h-10 flex-wrap items-center gap-x-3 text-sm tabular-nums">
    <span
      role="status"
      class="flex items-center gap-2 font-medium"
      :class="asking ? 'text-error' : 'text-highlighted'"
    >
      <UIcon
        :name="icon"
        class="size-4.5 shrink-0"
        :class="[
          !asking && 'text-lead',
          icon === 'i-lucide-loader-circle' && 'motion-safe:animate-spin',
        ]"
      />
      {{ state }}
    </span>
    <span v-if="doing" class="min-w-0 flex-1 basis-0 truncate text-muted">{{ doing }}</span>
    <span class="ml-auto shrink-0 text-muted">
      <span class="max-sm:hidden">Spent </span>
      <span title="Cost of the conversation">{{ costText(cost) }}</span>
    </span>
  </div>
</template>
