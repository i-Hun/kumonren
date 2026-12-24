<script setup lang="ts">
import type { components } from '~/types/api'

type Found = components['schemas']['SkillInUse']

const api = useHubApi()
const { me } = useSession()
const words = ref('')
const found = ref<Found[]>([])
const written = ref<{ scope: string; name: string; version: number; state: string }[]>([])
const problem = ref('')
const name = ref('')
const scope = ref('')

const ownScope = computed(() => (me.value ? `personal/${me.value.id}` : ''))
// The rules of the hub, so that nobody writes a text that cannot be saved.
const validName = computed(
  () => name.value.length <= 64 && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(name.value),
)
const validScope = computed(() =>
  /^(personal\/[^/\s]+|team\/[a-z0-9-]+|company)?$/.test(scope.value.trim()),
)

async function search() {
  const { data, error, response } = await api.GET('/api/v1/skills', {
    params: { query: { words: words.value } },
  })
  if (data) {
    found.value = data.in_use
    written.value = data.written
    problem.value = ''
  } else {
    problem.value = problemText(error, response.status)
  }
}

async function start() {
  await navigateTo(skillPage(scope.value.trim() || ownScope.value, name.value, '/versions/1'))
}

onMounted(search)
</script>

<template>
  <SignedIn>
    <div class="space-y-8">
      <section class="space-y-3">
        <h1 class="text-2xl font-semibold text-highlighted">Skills</h1>
        <form class="flex gap-2" @submit.prevent="search">
          <UInput v-model="words" aria-label="Words to look for" class="grow" />
          <UButton type="submit">Search</UButton>
        </form>
        <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
        <p v-else-if="!found.length">No skill in use was found.</p>
        <ul v-else class="space-y-2">
          <li v-for="skill in found" :key="`${skill.scope} ${skill.name}`">
            <ULink :to="skillPage(skill.scope, skill.name)" class="font-semibold">
              {{ skill.name }}
            </ULink>
            <span class="text-sm text-muted"> {{ skill.scope }}, version {{ skill.version }}</span>
            <p>{{ skill.description }}</p>
          </li>
        </ul>
      </section>
      <section v-if="written.length" class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">Skills that you write</h2>
        <ul class="space-y-1">
          <li v-for="skill in written" :key="`${skill.scope} ${skill.name}`">
            <ULink :to="skillPage(skill.scope, skill.name)">{{ skill.name }}</ULink>
            <span class="text-sm text-muted">
              {{ skill.scope }}, version {{ skill.version }}, {{ stateWords(skill.state) }}
            </span>
          </li>
        </ul>
      </section>
      <section class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">New skill</h2>
        <form class="flex flex-wrap gap-2" @submit.prevent="start">
          <UInput v-model="name" aria-label="Name of the new skill" placeholder="name" />
          <UInput v-model="scope" aria-label="Scope of the new skill" :placeholder="ownScope" />
          <UButton type="submit" :disabled="!validName || !validScope">Write it</UButton>
        </form>
        <p class="text-sm text-muted">
          Lowercase letters, digits and single hyphens. A scope is team/name, company or your own.
        </p>
      </section>
    </div>
  </SignedIn>
</template>
