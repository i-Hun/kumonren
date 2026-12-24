<script setup lang="ts">
import type { components } from '~/types/api'

type Connection = components['schemas']['Connection']

const api = useHubApi()
const connections = ref<Connection[]>()
const problem = ref('')
const busy = ref(false)

/** How the sign-in at the provider ended: the hub puts it into the address. */
const ended = ref(connectionEnded(useRoute().query.result))

async function load() {
  const { data, error, response } = await api.GET('/api/v1/connections')
  if (data) connections.value = data.connections
  else problem.value = problemText(error, response.status)
}

function start() {
  busy.value = true
  problem.value = ''
  ended.value = undefined
}

async function connect(server: string) {
  start()
  const { data, error, response } = await api.POST('/api/v1/connections/{server}', {
    params: { path: { server } },
  })
  if (data) await navigateTo(data.address, { external: true })
  else {
    problem.value = problemText(error, response.status)
    busy.value = false
  }
}

async function disconnect(server: string) {
  start()
  const { error, response } = await api.DELETE('/api/v1/connections/{server}', {
    params: { path: { server } },
  })
  if (error) problem.value = problemText(error, response.status)
  else await load()
  busy.value = false
}

onMounted(load)
</script>

<template>
  <SignedIn>
    <div class="space-y-3">
      <h1 class="text-2xl font-semibold text-highlighted">Your accounts</h1>
      <p>The agent works in these services as you, and sees only what you may see there.</p>
      <p v-if="ended" :role="ended.good ? 'status' : 'alert'">{{ ended.text }}</p>
      <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
      <p v-if="connections && !connections.length">No service needs an account of yours.</p>
      <ul v-else class="space-y-2">
        <li v-for="one in connections" :key="one.server" class="flex items-center gap-3">
          <div class="grow">
            <span class="font-semibold">{{ one.server }}</span>
            <p class="text-sm text-muted">{{ one.description || 'Not for you any more.' }}</p>
          </div>
          <UButton
            v-if="one.description"
            :aria-label="`${one.connected ? 'Connect again' : 'Connect'} ${one.server}`"
            :variant="one.connected ? 'subtle' : 'solid'"
            :disabled="busy"
            @click="connect(one.server)"
          >
            {{ one.connected ? 'Connect again' : 'Connect' }}
          </UButton>
          <UButton
            v-if="one.connected"
            :aria-label="`Disconnect ${one.server}`"
            color="neutral"
            variant="subtle"
            :disabled="busy"
            @click="disconnect(one.server)"
          >
            Disconnect
          </UButton>
        </li>
      </ul>
    </div>
  </SignedIn>
</template>
