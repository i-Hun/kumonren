<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import { noticeText } from '~/utils/notice'
import type { CardCheck } from '~/utils/resultCheck'

const { check } = defineProps<{ check: CardCheck }>()
const missing = computed(() => missingText(check))
</script>

<template>
  <PageSection :title="t('resultCheck.title')">
    <p>{{ checkedBy(check) }}</p>
    <p v-if="check.handoff" class="text-sm wrap-anywhere text-muted">
      {{ noticeText(check.handoff.note, check.handoff.code) }}
    </p>
    <ul v-else-if="check.policy" class="text-sm wrap-anywhere text-muted">
      <li v-if="check.policy.verifier">
        {{
          t('resultCheck.agentNamed', {
            role: t('resultCheck.verifier'),
            name: check.policy.verifier,
          })
        }}
      </li>
      <li v-if="check.policy.reviewer">
        {{
          t('resultCheck.agentNamed', {
            role: t('resultCheck.reviewer'),
            name: check.policy.reviewer,
          })
        }}
      </li>
      <li v-if="check.policy.change">
        {{ t('resultCheck.change', { change: check.policy.change }) }}
      </li>
      <li>{{ t('resultCheck.checkList', { names: check.policy.checks.join(', ') }) }}</li>
      <li>
        {{
          t('resultCheck.limits', {
            n: numberText(check.policy.max_attempts),
            budget: dollars(check.policy.budget_micro),
            time: timeText(check.policy.deadline),
          })
        }}
      </li>
    </ul>
    <div v-if="missing.length">
      <h3 class="font-semibold">{{ t('resultCheck.missing') }}</h3>
      <ul class="list-disc pl-5 wrap-anywhere">
        <li v-for="one in missing" :key="one">{{ one }}</li>
      </ul>
    </div>
  </PageSection>
</template>
