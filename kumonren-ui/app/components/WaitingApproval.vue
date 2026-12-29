<script setup lang="ts">
import type { components } from '~/types/api'
import type { Decision } from '~/types/chat'
import { t } from '~/utils/i18n'
import { problemText, type Failure } from '~/utils/outcome'

const { approval } = defineProps<{ approval: components['schemas']['WaitingApproval'] }>()
const emit = defineEmits<{ answered: [] }>()

const api = useHub()
const busy = ref<Decision | null>(null)
const problem = shallowRef<Failure>()

async function answer(decision: Decision) {
  busy.value = decision
  problem.value = undefined
  const done = await outcome(
    api.POST('/api/v1/approvals/{id}', {
      params: { path: { id: approval.id } },
      body: { decision, action_digest: approval.action_digest },
    }),
  )
  if (!done.ok) problem.value = done
  busy.value = null
  emit('answered')
}
</script>

<template>
  <AskingPanel
    :title="
      approval.tool === 'call_tools'
        ? t('admin.allowCalls')
        : t('admin.allowCall', { tool: approval.tool })
    "
    icon="i-lucide-hand"
  >
    <p class="text-sm wrap-anywhere">{{ t('chat.askedFor', { person: approval.asked_for }) }}</p>
    <CallArguments :text="approval.arguments" :tool="approval.tool" />
    <ErrorNote v-if="approval.earlier_outcome_unknown" quiet :text="t('admin.unknownCall')" />
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <div class="flex flex-wrap items-center gap-x-4 gap-y-3">
      <p class="min-w-56 flex-1 text-sm text-muted">
        {{ t('admin.allowOnce') }}
        <time :datetime="approval.expires_at" class="whitespace-nowrap">{{
          dateTime(approval.expires_at)
        }}</time>.
      </p>
      <div class="flex gap-2 max-sm:w-full">
        <UButton
          color="neutral"
          variant="outline"
          class="justify-center max-sm:flex-1"
          :loading="busy === 'deny'"
          :disabled="busy !== null"
          @click="answer('deny')"
        >
          {{ t('admin.deny') }}
        </UButton>
        <UButton
          class="justify-center max-sm:flex-1"
          :loading="busy === 'approve'"
          :disabled="busy !== null"
          @click="answer('approve')"
        >
          {{ t('admin.approve') }}
        </UButton>
      </div>
    </div>
  </AskingPanel>
</template>
