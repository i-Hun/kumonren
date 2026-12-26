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
const templates = ref<components['schemas']['AgentTemplate'][]>([])
/** A template is named like an agent, so this is none of them. */
const empty = 'Empty file'
const template = ref(empty)
/** Without the templates the lists and the empty file still work. */
const noTemplates = ref('')

const ownScope = computed(() => (session.person ? `personal/${session.person.id}` : ''))
// The rules of the hub, so that nobody writes a text that cannot be saved.
const validName = computed(
  () => name.value.length <= 64 && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(name.value),
)
const validScope = computed(() =>
  /^(personal\/[^/\s]+|team\/[a-z0-9-]+|company)?$/.test(scope.value.trim()),
)

const starts = computed(() => [empty, ...templates.value.map((one) => one.name)])
const chosen = computed(() => templates.value.find((one) => one.name === template.value))
// The name follows the template until the person writes their own.
watch(chosen, (one, before) => {
  if (one && (!name.value || name.value === before?.name)) name.value = one.name
})

async function loadTemplates() {
  if (!ownScope.value) return
  const read = await outcome(
    api.GET('/api/v1/agent-templates', { params: { query: { scope: ownScope.value } } }),
  )
  if (read.ok) templates.value = read.data.templates
  noTemplates.value = read.ok ? '' : problemText(read)
}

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
  await loadTemplates()
}

async function start() {
  const page = agentPage(scope.value.trim() || ownScope.value, name.value, '/versions/1')
  const query = chosen.value ? { ...page.query, template: chosen.value.name } : page.query
  await navigateTo({ ...page, query })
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
        <USelect
          v-if="templates.length"
          v-model="template"
          :items="starts"
          aria-label="Start from"
          class="min-w-40"
        />
        <UButton type="submit" :disabled="!validName || !validScope">Write it</UButton>
      </form>
      <p v-if="chosen" class="max-w-prose text-sm">{{ chosen.description }}</p>
      <ErrorNote v-if="noTemplates" :text="noTemplates" />
      <p class="text-sm text-muted">
        Lowercase letters, digits and single hyphens. A scope is team/name, company or your own.
      </p>
    </PageSection>
  </ScrollPage>
</template>
