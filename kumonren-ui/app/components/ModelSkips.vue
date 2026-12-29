<script setup lang="ts">
import type { components } from '~/types/api'
import { language, t } from '~/utils/i18n'

defineProps<{ skipped: components['schemas']['ModelSkip'][] }>()

const reasons = computed(() => ({
  not_in_catalogue: t('modelPurposes.skipNotInCatalogue'),
  context_too_large: t('modelPurposes.skipContext'),
  no_images: t('modelPurposes.skipImages'),
  cooling: t('modelPurposes.skipCooling'),
  no_time: t('modelPurposes.skipTime'),
  quota: t('modelPurposes.skipQuota'),
  unavailable: t('modelPurposes.skipUnavailable'),
  price: t('modelPurposes.skipPrice'),
}))

function when(until: string) {
  return new Date(until).toLocaleString(language())
}
</script>

<template>
  <ul v-if="skipped.length" :aria-label="t('modelPurposes.skipped')" class="text-muted">
    <li v-for="skip in skipped" :key="skip.model">
      {{ t('modelPurposes.skip', { model: skip.model, reason: reasons[skip.reason] }) }}
      <template v-if="skip.until">
        · {{ t('modelPurposes.resetAt', { time: when(skip.until) }) }}
      </template>
    </li>
  </ul>
</template>
