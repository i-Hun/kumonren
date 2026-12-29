<script setup lang="ts">
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'

defineProps<{ attempt: Pick<components['schemas']['Attempt'], 'model' | 'cost_micro'> }>()
</script>

<template>
  <p class="text-sm wrap-anywhere text-muted">
    {{ attempt.model ?? t('personalBoard.modelNotRecorded') }} ·
    {{
      attempt.cost_micro == null ? t('personalBoard.costUnavailable') : dollars(attempt.cost_micro)
    }}
  </p>
</template>
