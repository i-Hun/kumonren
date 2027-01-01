<script setup lang="ts">
import { t } from '~/utils/i18n'
import { chats, saveChat, setupProblem, type ChatChoice, type Setup } from '~/utils/setup'

/** Several chats of different kinds work together, and none is fine. */
const { setup, busy, captureAccess } = defineProps<{
  setup: Setup
  busy: boolean
  captureAccess: () => AbortSignal | undefined
}>()
const emit = defineEmits<{ saved: [revision: number, access: AbortSignal] }>()
const api = useHub()

const kinds = computed(() => [
  { value: 'none' as ChatChoice['kind'], label: t('setup.noChat') },
  ...chats.map(({ value, name }) => ({ value: value as ChatChoice['kind'], label: name })),
])
/** A hub of the version with one chat answers `chat` alone. */
const linked = computed(
  () => setup.chats ?? (setup.chat && setup.chat.kind !== 'none' ? [setup.chat] : []),
)
const other = computed(() => linked.value.some((chat) => chat.kind === 'other'))
const connected = computed(() =>
  chats.filter(({ value }) => linked.value.some((chat) => chat.kind === value)),
)
const kind = ref<ChatChoice['kind'] | undefined>(
  (connected.value[0]?.value as ChatChoice['kind']) ?? (other.value ? undefined : 'none'),
)
/** What the hub has for the kind that is chosen here. */
const current = computed(() => linked.value.find((chat) => chat.kind === kind.value))
const url = ref(linked.value.find((chat) => chat.kind === 'mattermost')?.url ?? '')
const token = ref('')
const appToken = ref('')
const botToken = ref('')
const pending = shallowRef<AbortSignal>()
const working = computed(() => pending.value !== undefined && pending.value === captureAccess())
const problem = ref('')

function choice(selected: ChatChoice['kind']): ChatChoice {
  if (selected === 'mattermost')
    return {
      kind: selected,
      keep_others: true,
      url: url.value.trim(),
      ...(token.value && { token: token.value }),
    }
  if (selected === 'telegram')
    return { kind: selected, keep_others: true, ...(token.value && { token: token.value }) }
  if (selected === 'slack')
    return {
      kind: selected,
      keep_others: true,
      ...(appToken.value && { app_token: appToken.value }),
      ...(botToken.value && { bot_token: botToken.value }),
    }
  return { kind: selected }
}

async function save(off = false) {
  if (!kind.value || working.value || busy) return
  const access = captureAccess()
  if (!access) return
  pending.value = access
  problem.value = ''
  // A hub with one chat knows no `off` of a kind: there, off is none.
  const stop: ChatChoice = setup.chats ? { kind: kind.value, off } : { kind: 'none' }
  const done = await saveChat(api, off ? stop : choice(kind.value), access)
  if (pending.value === access) pending.value = undefined
  if (access.aborted) return
  if (!done.ok) return void (problem.value = setupProblem(done))
  token.value = appToken.value = botToken.value = ''
  emit('saved', done.data.revision, access)
}
</script>

<template>
  <form class="max-w-prose space-y-3" data-test="chat" @submit.prevent="save()">
    <p v-if="other" class="text-sm text-muted">{{ t('setup.otherChat') }}</p>
    <p v-if="connected.length" class="text-sm text-muted">
      {{ t('setup.connectedChats', { chats: connected.map(({ name }) => name).join(', ') }) }}
    </p>
    <UFormField :label="t('setup.chat')">
      <USelect v-model="kind" :items="kinds" class="w-full" />
    </UFormField>
    <UFormField v-if="kind === 'mattermost'" :label="t('setup.url')">
      <UInput v-model="url" name="chat-url" type="url" class="w-full" />
    </UFormField>
    <UFormField
      v-if="kind === 'mattermost' || kind === 'telegram'"
      :label="t('setup.token')"
      :help="current?.token_set ? t('setup.tokenSet') : undefined"
    >
      <UInput v-model="token" name="token" type="password" autocomplete="off" class="w-full" />
    </UFormField>
    <template v-if="kind === 'slack'">
      <UFormField :label="t('setup.appToken')">
        <UInput
          v-model="appToken"
          name="app-token"
          type="password"
          autocomplete="off"
          class="w-full"
        />
      </UFormField>
      <UFormField :label="t('setup.botToken')">
        <UInput
          v-model="botToken"
          name="bot-token"
          type="password"
          autocomplete="off"
          class="w-full"
        />
      </UFormField>
    </template>
    <ErrorNote v-if="problem" :text="problem" />
    <div class="flex flex-wrap gap-2">
      <UButton
        type="submit"
        color="neutral"
        variant="outline"
        :loading="working"
        :disabled="busy || !kind"
      >
        {{ t('setup.saveChat') }}
      </UButton>
      <UButton
        v-if="current"
        color="neutral"
        variant="ghost"
        :disabled="busy || working"
        @click="save(true)"
      >
        {{ t('setup.chatOff') }}
      </UButton>
    </div>
  </form>
</template>
