<script setup lang="ts">
import type { Cost, Step, Turn } from '~/types/chat'
import { t } from '~/utils/i18n'
import { costText } from '~/utils/money'
import { asksNow, doingNow, isLive, stallStep, until } from '~/utils/turnState'

const {
  turn = null,
  steps = [],
  connected = true,
} = defineProps<{
  turn?: Turn | null
  /** Of this turn, as far as they are read. */
  steps?: Step[]
  cost: Cost
  connected?: boolean
}>()

const state = computed(() => {
  let word: string
  switch (turn?.state) {
    case 'running':
      word = turn.stall ? t('chat.stalled') : t('chat.working')
      break
    case 'stopping':
      word = t('chat.stopping')
      break
    case 'waiting':
      word = turn.stall
        ? t('chat.paused')
        : turn.looks_again_at
          ? t('chat.nextLook')
          : turn.limit_looks_again_at
            ? t('chat.waitingForMoney')
            : turn.models_resume_at
              ? t('chat.waitingForModels')
              : t('chat.waiting')
      break
    default:
      return t('chat.ready')
  }
  return connected ? word : t('chat.reconnecting', { state: word })
})
/** The agent waits for this person, and not for a time. */
const asking = computed(() => !!turn && asksNow(turn))
const doing = computed(() => {
  if ((turn?.state === 'running' || turn?.state === 'waiting') && turn.stall) {
    return stallStep(turn.stall.step)
  }
  if (turn?.state === 'running') return doingNow(turn, steps)
  if (turn?.state === 'waiting' && turn.approval) {
    return t('chat.approvalUntil', {
      tool: turn.approval.tool,
      time: until(turn.approval.expires_at),
    })
  }
  return ''
})
const icon = computed(() => {
  if (asking.value) return 'i-lucide-hand'
  if (turn?.state === 'running' && turn.stall) return 'i-lucide-circle-alert'
  if (!turn || !isLive(turn)) return 'i-lucide-circle-check'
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
      <span class="max-sm:hidden">{{ t('chat.spent') }}{{ ' ' }}</span>
      <span :title="t('chat.cost')">{{ costText(cost) }}</span>
    </span>
  </div>
</template>
