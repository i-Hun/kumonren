<script setup lang="ts">
import type { ListedConversation } from '~/types/chat'
import { t } from '~/utils/i18n'
import { problemText, type Failure } from '~/utils/outcome'

const { entry } = defineProps<{ entry: ListedConversation }>()
const emit = defineEmits<{ closed: [] }>()
const open = defineModel<boolean>('open', { required: true })

const conversations = useConversationsStore()
const problem = shallowRef<Failure | null>(null)
const removing = ref(false)
const button = useTemplateRef('button')
/** Grows when the dialog opens: a late answer does not speak in the next one. */
let opening = 0

watch(
  open,
  (is) => {
    if (!is) return
    opening += 1
    problem.value = null
    removing.value = false
  },
  { immediate: true },
)

async function remove() {
  const now = opening
  removing.value = true
  problem.value = null
  const done = await conversations.remove(entry)
  if (now !== opening) return
  removing.value = false
  if (done.ok) {
    open.value = false
    return
  }
  problem.value = done
  // The button was disabled meanwhile and has lost the focus.
  await nextTick()
  button.value?.$el.focus()
}

function close(event: Event) {
  event.preventDefault()
  emit('closed')
}
</script>

<template>
  <UModal
    v-model:open="open"
    :title="t('chat.removeTitle')"
    :description="t('chat.removeDescription')"
    :close="false"
    :content="{ onCloseAutoFocus: close }"
  >
    <template #body>
      <div class="grid gap-4">
        <p class="font-semibold wrap-anywhere">{{ entry.title }}</p>
        <ErrorNote v-if="problem" :text="problemText(problem)" />
        <div class="flex justify-end gap-2.5">
          <UButton color="neutral" variant="outline" @click="open = false">{{
            t('chat.cancel')
          }}</UButton>
          <UButton ref="button" :loading="removing" @click="remove">{{ t('chat.remove') }}</UButton>
        </div>
      </div>
    </template>
  </UModal>
</template>
