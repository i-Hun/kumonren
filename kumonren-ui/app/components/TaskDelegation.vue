<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'

defineProps<{
  board: BoardAdapter
  delegation: components['schemas']['Delegation']
}>()
const emit = defineEmits<{ answered: [] }>()
</script>

<template>
  <div class="border-y border-default">
    <DelegationNode
      v-if="delegation.lead"
      :board="board"
      :node="delegation.lead"
      :role="t('delegation.lead')"
      @answered="emit('answered')"
    />
    <ul :aria-label="t('delegation.executors')" class="divide-y divide-default">
      <li
        v-for="(part, index) in delegation.parts"
        :key="part.task_id ?? index"
        class="border-l-2 border-default pl-3 md:ml-3 md:pl-4"
      >
        <DelegationNode
          :board="board"
          :node="part"
          :role="t('delegation.executor')"
          @answered="emit('answered')"
        />
      </li>
    </ul>
  </div>
</template>
