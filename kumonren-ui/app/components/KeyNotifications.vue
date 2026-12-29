<script setup lang="ts">
import { language, t } from '~/utils/i18n'
import type { Failure, Outcome } from '~/utils/outcome'

/**
 * Where a program hears that a turn has ended or waits: the program of one key, or without
 * `keyId` the one that the person names for all of their own conversations.
 */
const props = defineProps<{ keyId?: string; name: string }>()

const api = useHub()
const path = { path: { id: props.keyId ?? '' } }

/** The address that is stored. Undefined until the hub has answered. */
const stored = ref<{ url: string | null; failing_since: string | null }>()
const url = ref('')
const secret = ref('')
const problem = shallowRef<Failure>()
const busy = ref(false)

async function load() {
  const read = await outcome(
    props.keyId
      ? api.GET('/api/v1/keys/{id}/notifications', { params: path })
      : api.GET('/api/v1/notifications'),
  )
  if (read.ok) stored.value = read.data
  else problem.value = read
}

async function change<T>(send: Promise<Outcome<T>>): Promise<T | undefined> {
  busy.value = true
  problem.value = undefined
  secret.value = ''
  const answer = await send
  if (!answer.ok) problem.value = answer
  await load()
  busy.value = false
  return answer.ok ? answer.data : undefined
}

async function save() {
  const body = { url: url.value.trim() }
  const made = await change(
    outcome(
      props.keyId
        ? api.PUT('/api/v1/keys/{id}/notifications', { params: path, body })
        : api.PUT('/api/v1/notifications', { body }),
    ),
  )
  if (made) secret.value = made.secret
}

function switchOff() {
  return change(
    outcome(
      props.keyId
        ? api.DELETE('/api/v1/keys/{id}/notifications', { params: path })
        : api.DELETE('/api/v1/notifications'),
    ),
  )
}

onMounted(async () => {
  await load()
  url.value = stored.value?.url ?? ''
})
</script>

<template>
  <div class="space-y-2">
    <p v-if="keyId" class="text-sm">
      {{ t('admin.keyWebhook') }}
    </p>
    <p v-else class="text-sm">
      {{ t('admin.conversationWebhook') }}
    </p>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <p v-if="stored?.failing_since" role="status">
      {{
        t('admin.webhookFail', { date: new Date(stored.failing_since).toLocaleString(language()) })
      }}
    </p>
    <form class="flex gap-2" @submit.prevent="save">
      <UInput
        v-model="url"
        :aria-label="t('admin.notifyAddress', { name })"
        :placeholder="t('admin.webhookExample')"
        class="grow"
      />
      <UButton type="submit" :disabled="busy || url.trim() === ''">{{
        t('admin.saveAddress')
      }}</UButton>
      <UButton
        v-if="stored?.url"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="switchOff"
      >
        {{ t('admin.switchOff') }}
      </UButton>
    </form>
    <div v-if="secret" class="space-y-1">
      <p>
        {{ t('admin.copySecret') }}
      </p>
      <UInput
        :model-value="secret"
        readonly
        :aria-label="t('admin.signatureSecret')"
        class="w-full font-mono"
      />
    </div>
  </div>
</template>
