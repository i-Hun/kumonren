<script setup lang="ts">
import { t } from '~/utils/i18n'
import { priorityName, type Priority } from '~/utils/priority'
import type { components } from '~/types/api'

const props = defineProps<{ history: components['schemas']['CardChange'][]; personal: boolean }>()
const session = useSessionStore()

// A change that this page does not know keeps its code.
const changes: Record<string, () => string> = {
  accept: () => t('boardTools.changeAccept'),
  assign: () => t('boardTools.changeAssign'),
  block: () => t('boardTools.changeBlock'),
  cancel: () => t('boardTools.changeCancel'),
  claim: () => t('boardTools.changeClaim'),
  create: () => t('boardTools.changeCreate'),
  edit: () => t('boardTools.changeEdit'),
  'file.removed': () => t('boardTools.changeFileRemoved'),
  finish: () => t('boardTools.changeFinish'),
  link: () => t('boardTools.changeLink'),
  model: () => t('boardTools.changeModel'),
  priority: () => t('boardTools.changePriority'),
  release: () => t('boardTools.changeRelease'),
  schedule: () => t('boardTools.changeSchedule'),
  scheduled_start: () => t('boardTools.changeScheduledStart'),
  send_back: () => t('boardTools.changeSendBack'),
  stop: () => t('boardTools.changeStop'),
  unblock: () => t('boardTools.changeUnblock'),
  unlink: () => t('boardTools.changeUnlink'),
}
// What the agent decided for the person of a personal card.
const decisions: Record<string, () => string> = {
  restart: () => t('boardTools.decisionRestart'),
  drop: () => t('boardTools.decisionDrop'),
  correct: () => t('boardTools.decisionCorrect'),
  model: () => t('boardTools.decisionModel'),
  split: () => t('boardTools.decisionSplit'),
  answer: () => t('boardTools.decisionAnswer'),
  accept: () => t('boardTools.decisionAccept'),
  send_back: () => t('boardTools.decisionSendBack'),
  idea: () => t('boardTools.decisionIdea'),
  plan: () => t('boardTools.decisionPlan'),
  grow: () => t('boardTools.decisionGrow'),
  final: () => t('boardTools.decisionFinal'),
  send: () => t('boardTools.decisionSend'),
  message: () => t('boardTools.decisionMessage'),
  sched: () => t('boardTools.decisionSched'),
  skill: () => t('boardTools.decisionSkill'),
}
const names: Record<string, () => string> = {
  agent: () => t('boardTools.byAgent'),
  hub: () => t('boardTools.byHub'),
  schedule: () => t('boardTools.bySchedule'),
  installation: () => t('boardTools.byInstallation'),
}

function what({ change, detail }: components['schemas']['CardChange']) {
  if (change === 'agent_decision' && detail)
    return t('boardTools.changeDecision', { what: decisions[detail]?.() ?? detail })
  const value =
    detail &&
    (change === 'assign'
      ? assigneeName(detail, session.person?.id, props.personal)
      : change === 'priority'
        ? priorityName(detail as Priority)
        : detail)
  return [changes[change]?.() ?? change, value].filter(Boolean).join(' ')
}

function line(entry: components['schemas']['CardChange']) {
  const { who } = entry
  return t('boardTools.historyEntry', {
    what: what(entry),
    who: names[who]?.() ?? assigneeName(who, session.person?.id),
  })
}
</script>

<template>
  <PageSection :title="t('boardTools.history')">
    <ol class="space-y-1 text-sm" :aria-label="t('boardTools.cardHistory')">
      <li v-for="(entry, at) in history" :key="at" class="wrap-anywhere">
        <span class="text-muted">{{ timeText(entry.at) }}</span>
        {{ line(entry) }}
      </li>
    </ol>
  </PageSection>
</template>
