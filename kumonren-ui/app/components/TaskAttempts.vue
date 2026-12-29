<script setup lang="ts">
import { attemptNote } from '~/utils/notice'
import { t, numberText } from '~/utils/i18n'
import type { components } from '~/types/api'

defineProps<{
  attempts: components['schemas']['Attempt'][]
  evidenceRequired?: boolean
  personal?: boolean
}>()

const session = useSessionStore()
const answers = computed(() => ({
  accepted: t('boards.accepted'),
  sent_back: t('boards.sentBack'),
  unblocked: t('boards.unblocked'),
}))
</script>

<template>
  <div class="divide-y divide-default border-y border-default">
    <p
      v-if="attempts.some((attempt) => attempt.who === agent && attempt.cost_micro === null)"
      class="py-2.5 text-sm text-muted"
    >
      {{ personal ? t('personalBoard.conversationCosts') : t('personalBoard.splitCosts') }}
    </p>
    <article v-for="attempt in attempts" :key="attempt.revision" class="space-y-1 py-2.5">
      <h3 class="font-semibold">
        {{
          t('boards.revision', {
            n: numberText(attempt.revision),
            who: assigneeName(attempt.who, session.person?.id),
          })
        }}
        <UBadge v-if="attempt.answer">
          {{ answers[attempt.answer] }}
        </UBadge>
      </h3>
      <AttemptModel :attempt="attempt" />
      <template v-if="attempt.result !== null">
        <template v-if="evidenceRequired">
          <div
            v-for="(entry, index) in evidenceIn(attempt.result)"
            :key="index"
            class="wrap-anywhere"
          >
            <span class="font-medium"
              >{{
                entry.label === 'Test result'
                  ? t('boards.testResult')
                  : entry.label === 'Screenshot'
                    ? t('boards.screenshot')
                    : t('boards.pullRequest')
              }}:
            </span>
            <pre v-if="entry.label === 'Test result'" class="whitespace-pre-wrap">{{
              entry.value
            }}</pre>
            <a
              v-else
              :href="entry.value"
              target="_blank"
              rel="noopener noreferrer"
              class="text-primary underline"
              >{{ entry.value }}</a
            >
          </div>
          <details>
            <summary class="cursor-pointer text-muted">{{ t('boards.fullResult') }}</summary>
            <p class="wrap-anywhere whitespace-pre-wrap">{{ attempt.result }}</p>
          </details>
        </template>
        <p v-else class="wrap-anywhere whitespace-pre-wrap">{{ attempt.result }}</p>
      </template>
      <FileLinks
        v-if="personal && attempt.files?.length"
        :address="{ team: null, name: attempt.files[0]!.conversation }"
        :files="attempt.files"
        :label="t('personalBoard.resultFiles')"
      />
      <p v-if="attempt.note !== null" class="wrap-anywhere whitespace-pre-wrap text-muted">
        {{ t('boards.attemptNote', { note: attemptNote(attempt) }) }}
      </p>
    </article>
  </div>
</template>
