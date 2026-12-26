<script setup lang="ts">
import type { components } from '~/types/api'

type Found = components['schemas']['SkillInUse']

const api = useHub()
const session = useSessionStore()
const found = ref<Found[]>([])
const written = ref<{ scope: string; name: string; version: number; state: string }[]>([])
const problem = ref('')
const loaded = ref(false)
const name = ref('')
const scope = ref('')

const ownScope = computed(() => (session.person ? `personal/${session.person.id}` : ''))
// The rules of the hub, so that nobody writes a text that cannot be saved.
const validName = computed(
  () => name.value.length <= 64 && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(name.value),
)
const validScope = computed(() =>
  /^(personal\/[^/\s]+|team\/[a-z0-9-]+|company)?$/.test(scope.value.trim()),
)

async function load() {
  // Agents are kept like skills, so the hub lists both.
  const read = await outcome(api.GET('/api/v1/skills'))
  if (read.ok) {
    found.value = read.data.in_use.filter((one) => one.agent)
    written.value = read.data.written.filter((one) => one.agent)
    loaded.value = true
    problem.value = ''
  } else {
    problem.value = problemText(read)
  }
}

async function start() {
  await navigateTo(agentPage(scope.value.trim() || ownScope.value, name.value, '/versions/1'))
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Agents">
    <section class="space-y-3">
      <ErrorNote v-if="problem" :text="problem" />
      <p v-else-if="loaded && !found.length">No agent is in use.</p>
      <ul v-else-if="found.length" class="divide-y divide-default border-y border-default">
        <li v-for="one in found" :key="`${one.scope} ${one.name}`" class="py-2.5 text-sm">
          <ULink :to="agentPage(one.scope, one.name)" class="font-semibold">{{ one.name }}</ULink>
          <span class="ml-2 text-sm text-muted">{{ one.scope }}, version {{ one.version }}</span>
          <p class="max-w-prose">{{ one.description }}</p>
        </li>
      </ul>
    </section>
    <PageSection v-if="written.length" title="Agents that you write">
      <ul class="divide-y divide-default border-y border-default">
        <li v-for="one in written" :key="`${one.scope} ${one.name}`" class="py-2 text-sm">
          <ULink :to="agentPage(one.scope, one.name)" class="font-semibold">{{ one.name }}</ULink>
          <span class="ml-2 text-sm text-muted">
            {{ one.scope }}, version {{ one.version }}, {{ stateWords(one.state) }}
          </span>
        </li>
      </ul>
    </PageSection>
    <PageSection title="New agent">
      <form class="flex flex-wrap gap-2" @submit.prevent="start">
        <UInput v-model="name" aria-label="Name of the new agent" placeholder="name" />
        <UInput v-model="scope" aria-label="Scope of the new agent" :placeholder="ownScope" />
        <UButton type="submit" :disabled="!validName || !validScope">Write it</UButton>
      </form>
      <p class="text-sm text-muted">
        Lowercase letters, digits and single hyphens. A scope is team/name, company or your own.
      </p>
    </PageSection>
  </ScrollPage>
</template>
