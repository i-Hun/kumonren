<script setup lang="ts">
import { t } from '~/utils/i18n'
import { outcome } from '~/utils/outcome'

/** What the bot could not send to WhatsApp, on the page of the chat or of its conversation. */
const { conversation = undefined } = defineProps<{ conversation?: string }>()

const api = useHub()
const agents = useAgents()
const held = shallowRef<{ why: string; conversation: string | null } | null>(null)

async function read() {
  if (!agents.value?.chat?.includes('WhatsApp')) return
  const done = await outcome(api.GET('/api/v1/mattermost'))
  if (done.ok) held.value = done.data.not_sent
}
watch(() => agents.value?.chat, read, { immediate: true })
// The bot tries a moment after an answer is there, and an open page should say what came of it.
let again: ReturnType<typeof setInterval>
onMounted(() => (again = setInterval(read, 30_000)))
onBeforeUnmount(() => clearInterval(again))

const shown = computed(() =>
  held.value && (conversation === undefined || held.value.conversation === conversation)
    ? held.value
    : null,
)
const text = computed(() =>
  shown.value?.why === 'reply_window'
    ? t('chat.whatsAppWindow')
    : t('chat.whatsAppReason', { reason: shown.value?.why }),
)
</script>

<template>
  <ErrorNote v-if="shown" quiet :title="t('chat.whatsAppFailed')" :text="text" />
</template>
