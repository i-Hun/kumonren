<script setup lang="ts">
import type { ListedConversation } from '~/types/chat'
import { t } from '~/utils/i18n'
import { problemText, type Failure } from '~/utils/outcome'

const { entry } = defineProps<{ entry: ListedConversation }>()
const emit = defineEmits<{ closed: [] }>()
const open = defineModel<boolean>('open', { required: true })

const conversations = useConversationsStore()
const title = ref('')
const problem = shallowRef<Failure | null>(null)
const saving = ref(false)
const field = useTemplateRef('field')
/** Grows when the dialog opens: a late answer does not speak in the next one. */
let opening = 0

watch(
  open,
  (is) => {
    if (!is) return
    opening += 1
    title.value = entry.title
    problem.value = null
    saving.value = false
  },
  { immediate: true },
)

async function save() {
  if (saving.value) return
  const now = opening
  saving.value = true
  const done = await conversations.rename(entry, title.value)
  if (now !== opening) return
  saving.value = false
  if (done.ok) {
    open.value = false
    return
  }
  problem.value = done
  field.value?.inputRef?.focus()
}

function selectTitle(event: Event) {
  event.preventDefault()
  field.value?.inputRef?.focus()
  field.value?.inputRef?.select()
}

function close(event: Event) {
  event.preventDefault()
  emit('closed')
}
</script>

<template>
  <UModal
    v-model:open="open"
    :title="t('chat.renameTitle')"
    :content="{ onOpenAutoFocus: selectTitle, onCloseAutoFocus: close }"
  >
    <template #body>
      <form class="grid gap-4" @submit.prevent="save">
        <UFormField
          :label="t('chat.title')"
          name="title"
          :error="problem ? problemText(problem) : undefined"
        >
          <UInput ref="field" v-model="title" name="title" autocomplete="off" class="w-full" />
        </UFormField>
        <div class="flex justify-end gap-2.5">
          <UButton color="neutral" variant="outline" @click="open = false">{{
            t('chat.cancel')
          }}</UButton>
          <UButton type="submit" :loading="saving">{{ t('chat.save') }}</UButton>
        </div>
      </form>
    </template>
  </UModal>
</template>
