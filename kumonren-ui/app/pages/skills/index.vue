<script setup lang="ts">
import type { components } from '~/types/api'

type Found = components['schemas']['SkillInUse']

const api = useHub()
const session = useSessionStore()
const words = ref('')
const found = ref<Found[]>([])
const written = ref<{ scope: string; name: string; version: number; state: string }[]>([])
const problem = ref('')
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

async function search() {
  const read = await outcome(
    api.GET('/api/v1/skills', {
      params: { query: { words: words.value } },
    }),
  )
  if (read.ok) {
    // Agents have their own page.
    found.value = read.data.in_use.filter((one) => !one.agent)
    written.value = read.data.written.filter((one) => !one.agent)
    problem.value = ''
  } else {
    problem.value = problemText(read)
  }
}

async function start() {
  await navigateTo(skillPage(scope.value.trim() || ownScope.value, name.value, '/versions/1'))
}

useWhenSignedIn(search)
</script>

<template>
  <ScrollPage title="Skills">
    <section class="space-y-3">
      <form class="flex gap-2" @submit.prevent="search">
        <UInput v-model="words" aria-label="Words to look for" class="grow" />
        <UButton type="submit" color="neutral" variant="outline">Search</UButton>
      </form>
      <ErrorNote v-if="problem" :text="problem" />
      <p v-else-if="!found.length">No skill in use was found.</p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <li v-for="skill in found" :key="`${skill.scope} ${skill.name}`" class="py-2.5 text-sm">
          <ULink :to="skillPage(skill.scope, skill.name)" class="font-semibold">
            {{ skill.name }}
          </ULink>
          <span class="ml-2 text-sm text-muted"
            >{{ skill.scope }}, version {{ skill.version }}</span
          >
          <p class="max-w-prose">{{ skill.description }}</p>
        </li>
      </ul>
    </section>
    <PageSection v-if="written.length" title="Skills that you write">
      <ul class="divide-y divide-default border-y border-default">
        <li v-for="skill in written" :key="`${skill.scope} ${skill.name}`" class="py-2 text-sm">
          <ULink :to="skillPage(skill.scope, skill.name)" class="font-semibold">
            {{ skill.name }}
          </ULink>
          <span class="ml-2 text-sm text-muted">
            {{ skill.scope }}, version {{ skill.version }}, {{ stateWords(skill.state) }}
          </span>
        </li>
      </ul>
    </PageSection>
    <PageSection title="New skill">
      <form class="flex flex-wrap gap-2" @submit.prevent="start">
        <UInput v-model="name" aria-label="Name of the new skill" placeholder="name" />
        <UInput v-model="scope" aria-label="Scope of the new skill" :placeholder="ownScope" />
        <UButton type="submit" :disabled="!validName || !validScope">Write it</UButton>
      </form>
      <p class="text-sm text-muted">
        Lowercase letters, digits and single hyphens. A scope is team/name, company or your own.
      </p>
      <p>
        There are ready ones elsewhere?
        <ULink to="/skill-import">Import skills</ULink>
      </p>
    </PageSection>
  </ScrollPage>
</template>
