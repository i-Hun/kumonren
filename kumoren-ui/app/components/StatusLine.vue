<script setup lang="ts">
import type { Cost, Turn } from '~/types/chat'
import { costText } from '~/utils/money'

const { turn = null, connected = true } = defineProps<{
  turn?: Turn | null
  /** The model fixed for the conversation, or the only one offered. */
  model: string
  profile: string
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
const dot = computed(() => {
  if (state.value === 'Ready') return 'bg-(--ui-border-accented)'
  if (turn?.state === 'waiting' && !turn.looks_again_at) return 'bg-asking-line'
  return 'bg-primary motion-safe:animate-pulse'
})
</script>

<template>
  <div class="flex flex-wrap gap-x-4 gap-y-0.5 px-1 pt-2 text-[0.8125rem] text-muted tabular-nums">
    <span role="status" class="mr-auto font-medium text-highlighted">
      <span class="mr-1.5 inline-block size-2 rounded-full" :class="dot" />{{ state }}
    </span>
    <span v-if="model" class="wrap-anywhere">{{ model }}</span>
    <span v-if="profile" class="hidden sm:inline">Profile: {{ profile }}</span>
    <span title="Cost of the conversation">{{ costText(cost) }}</span>
  </div>
</template>
