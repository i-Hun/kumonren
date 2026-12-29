<script setup lang="ts">
import { t } from '~/utils/i18n'
import { pathOf } from '~/utils/conversationApi'

const { source, personal } = defineProps<{ source: string; personal: boolean }>()

// Only the two dated personal citations are links. Other sources are free text.
const citation = computed(() => {
  if (!personal) return null
  const message = /^(\d{4}-\d{2}-\d{2}) conversation:([^/\s]+):(\d+)$/.exec(source)
  if (message) {
    const [, date, name, sequence] = message
    if (!name || name === '.' || name === '..') return null
    return {
      to: `${pathOf({ team: null, name })}#${sequence}`,
      label: t('library.conversationSource', { date, name, sequence }),
    }
  }
  const memory = /^(\d{4}-\d{2}-\d{2}) memory:([\w-]+)$/.exec(source)
  if (memory)
    return {
      to: `/memory#memory-${memory[2]}`,
      label: t('library.memorySource', { date: memory[1] }),
    }
  return null
})
</script>

<template>
  <ULink v-if="citation" :to="citation.to">{{ citation.label }}</ULink>
  <template v-else>{{ source }}</template>
</template>
