<script setup lang="ts">
import { t } from '~/utils/i18n'
import { priorityName } from '~/utils/priority'
defineProps<{ priority: Priority }>()
</script>

<template>
  <UBadge
    v-if="priority !== 'normal'"
    :color="priority === 'urgent' ? 'error' : priority === 'high' ? 'warning' : 'neutral'"
    variant="subtle"
    size="sm"
    :aria-label="t('boardTools.priorityOf', { priority: priorityName(priority) })"
    >{{ priorityName(priority) }}</UBadge
  >
</template>
