<script setup lang="ts">
/** Where the program of one key hears that a turn has ended or waits. */
const props = defineProps<{ keyId: string; name: string }>()

const api = useHubApi()
const path = { path: { id: props.keyId } }

/** The address that is stored. Undefined until the hub has answered. */
const stored = ref<{ url: string | null; failing_since: string | null }>()
const url = ref('')
const secret = ref('')
const problem = ref('')
const busy = ref(false)

async function load() {
  const { data, error, response } = await api.GET('/api/v1/keys/{id}/notifications', {
    params: path,
  })
  if (data) stored.value = data
  else problem.value = problemText(error, response.status)
}

async function change(send: () => Promise<{ error?: unknown; response: Response }>) {
  busy.value = true
  problem.value = ''
  secret.value = ''
  const { error, response } = await send()
  if (!response.ok) problem.value = problemText(error, response.status)
  await load()
  busy.value = false
}

function save() {
  return change(async () => {
    const answer = await api.PUT('/api/v1/keys/{id}/notifications', {
      params: path,
      body: { url: url.value.trim() },
    })
    if (answer.data) secret.value = answer.data.secret
    return answer
  })
}

function switchOff() {
  return change(() => api.DELETE('/api/v1/keys/{id}/notifications', { params: path }))
}

onMounted(async () => {
  await load()
  url.value = stored.value?.url ?? ''
})
</script>

<template>
  <div class="space-y-2">
    <p class="text-sm">
      Kumoren posts a short message there when a turn of this key ends or waits for you. It holds
      ids and no text: the program reads the rest with its key.
    </p>
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <p v-if="stored?.failing_since" role="status">
      Nothing has arrived there since {{ new Date(stored.failing_since).toLocaleString() }}. Each
      message is tried for a day.
    </p>
    <form class="flex gap-2" @submit.prevent="save">
      <UInput
        v-model="url"
        :aria-label="`Address for ${name}`"
        placeholder="https://hooks.example.com/kumoren"
        class="grow"
      />
      <UButton type="submit" :disabled="busy || url.trim() === ''">Save address</UButton>
      <UButton
        v-if="stored?.url"
        color="neutral"
        variant="subtle"
        :disabled="busy"
        @click="switchOff"
      >
        Switch off
      </UButton>
    </form>
    <div v-if="secret" class="space-y-1">
      <p>
        Copy the secret now, for the check of the signatures (Standard Webhooks). Kumoren cannot
        show it again, and an earlier one no longer works.
      </p>
      <UInput
        :model-value="secret"
        readonly
        aria-label="Secret of the signatures"
        class="w-full font-mono"
      />
    </div>
  </div>
</template>
