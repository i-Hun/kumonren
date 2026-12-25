<script setup lang="ts">
import type { paths } from '~/types/api'

type Teams = paths['/api/v1/teams']['get']['responses'][200]['content']['application/json']

const api = useHub()
const managed = ref<Teams | null>(null)
const team = ref('')
const made = ref('')
const problem = ref('')
const busy = ref(false)
const isTeamName = (name: string) => /^[a-z0-9-]{1,63}$/.test(name)

async function load() {
  const read = await outcome(api.GET('/api/v1/teams'))
  if (read.ok) {
    managed.value = read.data
    problem.value = ''
  } else problem.value = problemText(read)
}

async function show() {
  const name = team.value.trim()
  if (isTeamName(name)) await navigateTo(`/teams/${name}/board`)
}

async function create() {
  if (busy.value) return
  busy.value = true
  problem.value = ''
  const done = await outcome(api.POST('/api/v1/teams', { body: { team: made.value.trim() } }))
  if (done.ok) {
    made.value = ''
    await load()
  } else problem.value = problemText(done)
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Teams">
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <section v-if="managed" class="space-y-2">
      <h2 class="text-lg font-semibold text-highlighted">Teams you manage</h2>
      <p v-if="!managed.teams.length">You manage no team.</p>
      <ul v-else class="space-y-1">
        <li v-for="name in managed.teams" :key="name" class="flex gap-3">
          <ULink :to="`/teams/${name}`" class="font-semibold">{{ name }}</ULink>
          <ULink :to="`/teams/${name}/board`">Board of {{ name }}</ULink>
        </li>
      </ul>
    </section>
    <section v-if="managed?.may_create" class="space-y-2">
      <h2 class="text-lg font-semibold text-highlighted">New team</h2>
      <form class="flex gap-2" @submit.prevent="create">
        <UInput v-model="made" aria-label="Name of the new team" placeholder="name" />
        <UButton type="submit" :loading="busy" :disabled="!isTeamName(made.trim())">
          Create the team
        </UButton>
      </form>
    </section>
    <SandboxHosts v-if="managed?.may_create" />
    <section class="space-y-3">
      <h2 class="text-lg font-semibold text-highlighted">Board of a team</h2>
      <form class="flex gap-2" @submit.prevent="show">
        <UInput v-model="team" aria-label="Name of the team" placeholder="name" />
        <UButton type="submit" :disabled="!isTeamName(team.trim())">Open the board</UButton>
      </form>
      <p class="text-sm text-muted">Lowercase letters, digits and hyphens.</p>
    </section>
  </ScrollPage>
</template>
