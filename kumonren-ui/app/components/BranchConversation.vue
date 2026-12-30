<script setup lang="ts">
import type { Address } from '~/types/chat'
import { pathOf, type BranchPoint } from '~/utils/conversationApi'
import { t } from '~/utils/i18n'
import { problemText, type Failure } from '~/utils/outcome'

const { address, point } = defineProps<{ address: Address; point: BranchPoint }>()
const emit = defineEmits<{ closed: [event: Event] }>()
const open = defineModel<boolean>('open', { required: true })
const conversations = useConversationsStore()
const router = useRouter()
const session = useSessionStore()
const creating = ref(false)
const problem = shallowRef<Failure>()
const button = useTemplateRef('button')

watch(open, (is) => {
  if (is) problem.value = undefined
})

async function create() {
  if (creating.value) return
  const source = router.currentRoute.value.path
  const person = session.person?.id
  creating.value = true
  problem.value = undefined
  const done = await conversations.branch(address, point)
  creating.value = false
  if (!open.value || person !== session.person?.id || source !== router.currentRoute.value.path) {
    return
  }
  if (done.ok) {
    open.value = false
    await router.push(pathOf({ team: address.team, name: done.data.name }))
    return
  }
  problem.value = done
  await nextTick()
  button.value?.$el.focus()
}
</script>

<template>
  <UModal
    v-model:open="open"
    :title="t('chat.branchTitle')"
    :description="point.from === 'user' ? t('chat.branchMessageHint') : t('chat.branchReplyHint')"
    :close="false"
    :dismissible="!creating"
    :content="{ onCloseAutoFocus: (event: Event) => emit('closed', event) }"
  >
    <template #body>
      <div class="grid gap-4">
        <p>{{ t('chat.branchSandbox') }}</p>
        <ErrorNote v-if="problem" :text="problemText(problem)" />
        <div class="flex justify-end gap-2.5">
          <UButton color="neutral" variant="outline" :disabled="creating" @click="open = false">
            {{ t('chat.cancel') }}
          </UButton>
          <UButton ref="button" :loading="creating" @click="create">
            {{ t('chat.branchCreate') }}
          </UButton>
        </div>
      </div>
    </template>
  </UModal>
</template>
