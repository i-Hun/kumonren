<script setup lang="ts">
import type { paths } from '~/types/api'

type List = paths['/api/v1/sandbox-hosts']['get']['responses'][200]['content']['application/json']

/** Without `team`: the list of the company. */
const props = defineProps<{ team?: string }>()
const api = useHub()
const list = ref<List | null>(null)
const text = ref('')
const problem = ref('')
const busy = ref(false)

const now = computed(() => {
  const hosts = list.value?.hosts
  if (!hosts) return props.team ? 'As for the company.' : 'All that the operator allows.'
  return `Now: ${hosts.length ? hosts.join(', ') : 'None.'}`
})

async function load() {
  const read = await outcome(
    props.team
      ? api.GET('/api/v1/teams/{team}/sandbox-hosts', { params: { path: { team: props.team } } })
      : api.GET('/api/v1/sandbox-hosts'),
  )
  if (read.ok) {
    list.value = read.data
    text.value = read.data.hosts?.join(', ') ?? ''
  } else {
    list.value = null
    problem.value = problemText(read)
  }
}

/** `null` takes the list away. */
async function save(hosts: string[] | null) {
  if (busy.value) return
  busy.value = true
  problem.value = ''
  const at = { params: { path: { team: props.team ?? '' } } }
  const done = await outcome(
    hosts === null
      ? props.team
        ? api.DELETE('/api/v1/teams/{team}/sandbox-hosts', at)
        : api.DELETE('/api/v1/sandbox-hosts')
      : props.team
        ? api.PUT('/api/v1/teams/{team}/sandbox-hosts', { ...at, body: { hosts } })
        : api.PUT('/api/v1/sandbox-hosts', { body: { hosts } }),
  )
  if (done.ok) await load()
  else problem.value = problemText(done)
  busy.value = false
}

const typed = () =>
  text.value
    .split(',')
    .map((host) => host.trim())
    .filter(Boolean)

useWhenSignedIn(() => {
  problem.value = ''
  return load()
})
</script>

<template>
  <section class="space-y-2">
    <h2 class="text-lg font-semibold text-highlighted">
      {{ team ? 'Hosts of its sandboxes' : 'Hosts of sandboxes of teams without their own list' }}
    </h2>
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <template v-if="list">
      <p>{{ now }}</p>
      <p class="text-sm text-muted">A sandbox reaches no host that the operator does not allow.</p>
      <form v-if="list.may_change" class="flex flex-wrap gap-2" @submit.prevent="save(typed())">
        <UInput
          v-model="text"
          aria-label="Hosts, with commas between them"
          placeholder="pypi.org, mirror.example.com"
          class="min-w-64 grow"
        />
        <UButton type="submit" :loading="busy">Save the hosts</UButton>
        <UButton color="neutral" variant="subtle" :disabled="busy" @click="save(null)">
          Reset the list
        </UButton>
        <p class="w-full text-sm text-muted">
          Saving an empty field closes the network: no host is allowed. Reset the list to remove it.
        </p>
      </form>
    </template>
  </section>
</template>
