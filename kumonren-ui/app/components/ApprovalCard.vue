<script setup lang="ts">
import type { Approval, Decision } from '~/types/chat'
import { answerCard, readApprovalReview, type ApprovalReview } from '~/utils/conversationApi'
import { t } from '~/utils/i18n'

const { approval, turnId } = defineProps<{ approval: Approval; turnId: string }>()

const chat = useChatStore()
const title = computed(() =>
  approval.tool === 'call_tools'
    ? t('admin.allowCalls')
    : t('admin.allowCall', { tool: approval.tool }),
)
const review = shallowRef<ApprovalReview>()
const readingReview = shallowRef<AbortController>()
const reviewFailed = ref(false)
const canApprove = computed(
  () => !approval.private_review || review.value?.action_digest === approval.action_digest,
)

function clearReview() {
  readingReview.value?.abort()
  readingReview.value = undefined
  review.value = undefined
  reviewFailed.value = false
}

watch(
  [
    () => chat.visit,
    () => turnId,
    () => approval.id,
    () => approval.action_digest,
    () => approval.private_review,
    () => approval.waits_for.length,
  ],
  clearReview,
  { flush: 'sync' },
)
onBeforeUnmount(clearReview)

async function showReview() {
  const visit = chat.visit
  if (!visit || readingReview.value) return
  const request = new AbortController()
  readingReview.value = request
  review.value = undefined
  reviewFailed.value = false
  const read = await readApprovalReview(
    useHub(),
    visit.address,
    turnId,
    approval.id,
    request.signal,
  )
  if (readingReview.value !== request) return
  readingReview.value = undefined
  if (!read.ok || read.data.action_digest !== approval.action_digest) {
    reviewFailed.value = true
    return
  }
  review.value = read.data
}

function answer(decision: Decision) {
  const card = { turnId, id: approval.id, digest: approval.action_digest, decision }
  if (decision === 'approve' && approval.private_review) {
    if (!canApprove.value) return
    // Only the request sees the proof, not the store action's arguments or state.
    void chat.answer(card, (hub, address, answer) =>
      answerCard(hub, address, answer, review.value?.review_proof),
    )
  } else {
    clearReview()
    void chat.answer(card)
  }
}
</script>

<template>
  <AskingPanel :title="title" icon="i-lucide-hand">
    <CallArguments :text="approval.arguments" :tool="approval.tool" />
    <ErrorNote v-if="approval.earlier_outcome_unknown" quiet :text="t('admin.unknownCall')" />
    <p v-if="approval.waits_for.length" class="text-sm text-muted">
      {{ t('admin.waitingFor', { names: approval.waits_for.join(', ') }) }}
      <time :datetime="approval.expires_at" class="whitespace-nowrap">{{
        dateTime(approval.expires_at)
      }}</time>.
    </p>
    <template v-else>
      <div v-if="approval.private_review">
        <UButton
          color="neutral"
          variant="outline"
          :loading="readingReview !== undefined"
          :disabled="chat.visit === null || chat.busy !== null"
          @click="showReview"
        >
          {{ t('admin.reviewPrivateBody') }}
        </UButton>
        <ErrorNote v-if="reviewFailed" :text="t('admin.privateReviewFailed')" />
        <pre v-if="review" class="mt-2 font-mono text-xs wrap-anywhere whitespace-pre-wrap">{{
          review.body
        }}</pre>
      </div>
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
            :loading="chat.busy === 'deny'"
            :disabled="chat.busy !== null"
            @click="answer('deny')"
          >
            {{ t('admin.deny') }}
          </UButton>
          <UButton
            class="justify-center max-sm:flex-1"
            :loading="chat.busy === 'approve'"
            :disabled="chat.busy !== null || !canApprove"
            @click="answer('approve')"
          >
            {{ t('admin.approve') }}
          </UButton>
        </div>
      </div>
    </template>
  </AskingPanel>
</template>
