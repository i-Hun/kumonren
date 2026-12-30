<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

const session = useSessionStore()
const { waiting, load } = useApprovals()
const problem = shallowRef<Failure>()

async function read() {
  const answer = await load()
  problem.value = answer.ok ? undefined : answer
}

useWhenSignedIn(read)
</script>

<template>
  <ScrollPage :title="t('admin.approvals')">
    <PageSection :title="t('admin.waiting')">
      <p class="max-w-prose text-sm text-muted">{{ t('admin.approvalsHint') }}</p>
      <ErrorNote v-if="problem" :text="problemText(problem)" />
      <p v-if="waiting && !waiting.length">{{ t('admin.noApprovals') }}</p>
      <WaitingApproval v-for="one in waiting" :key="one.id" :approval="one" @answered="read" />
    </PageSection>
    <ApprovalRules v-if="session.reviews" :readonly="!session.administrator" />
    <PolicyPreview v-if="session.administrator" />
  </ScrollPage>
</template>
