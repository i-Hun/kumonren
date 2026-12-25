<script setup lang="ts">
import type { components } from '~/types/api'

type Connection = components['schemas']['Connection']

const api = useHub()
const connections = ref<Connection[]>()
const problem = ref('')
const busy = ref(false)

/** How the sign-in at the provider ended: the hub puts it into the address. */
const ended = ref(connectionEnded(useRoute().query.result))

async function load() {
  const read = await outcome(api.GET('/api/v1/connections'))
  if (read.ok) connections.value = read.data.connections
  else problem.value = problemText(read)
}

function start() {
  busy.value = true
  problem.value = ''
  ended.value = undefined
}

async function connect(server: string) {
  start()
  const begun = await outcome(
    api.POST('/api/v1/connections/{server}', { params: { path: { server } } }),
  )
  if (begun.ok) await navigateTo(begun.data.address, { external: true })
  else {
    problem.value = problemText(begun)
    busy.value = false
  }
}

async function disconnect(server: string) {
  start()
  const gone = await outcome(
    api.DELETE('/api/v1/connections/{server}', { params: { path: { server } } }),
  )
  if (gone.ok) await load()
  else problem.value = problemText(gone)
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Your accounts">
    <section class="space-y-3">
      <p>The agent works in these services as you, and sees only what you may see there.</p>
      <p v-if="ended?.good" role="status">{{ ended.text }}</p>
      <ErrorNote v-else-if="ended" :text="ended.text" />
      <ErrorNote v-if="problem" :text="problem" />
      <p v-if="connections && !connections.length">No service needs an account of yours.</p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <li
          v-for="one in connections"
          :key="one.server"
          class="flex flex-wrap items-center gap-2 py-2.5 text-sm"
        >
          <div class="grow">
            <span class="font-semibold text-highlighted">{{ one.server }}</span>
            <p class="text-sm text-muted">{{ one.description || 'Not for you any more.' }}</p>
            <p v-if="one.at_sign_in && !one.connected" class="text-sm text-muted">
              Kumonren connects it when you sign in the next time.
            </p>
          </div>
          <UButton
            v-if="one.description"
            :aria-label="`${one.connected ? 'Connect again' : 'Connect'} ${one.server}`"
            :color="one.connected ? 'neutral' : 'primary'"
            :variant="one.connected ? 'outline' : 'solid'"
            :disabled="busy"
            @click="connect(one.server)"
          >
            {{ one.connected ? 'Connect again' : 'Connect' }}
          </UButton>
          <UButton
            v-if="one.connected || one.at_sign_in"
            :aria-label="`${one.connected ? 'Disconnect' : 'Leave out'} ${one.server}`"
            color="neutral"
            variant="outline"
            :disabled="busy"
            @click="disconnect(one.server)"
          >
            {{ one.connected ? 'Disconnect' : 'Leave out' }}
          </UButton>
        </li>
      </ul>
    </section>
  </ScrollPage>
</template>
