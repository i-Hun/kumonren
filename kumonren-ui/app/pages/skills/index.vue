<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { components } from '~/types/api'

type Found = components['schemas']['SkillInUse']

const { team = undefined } = defineProps<{ team?: string }>()
const api = useHub()
const session = useSessionStore()
const words = ref('')
const found = ref<Found[]>([])
const written = ref<{ scope: string; name: string; version: number; state: string }[]>([])
const problem = shallowRef<Failure>()
const name = ref('')
const scope = ref('')

const ownScope = computed(() =>
  team ? `team/${team}` : session.person ? `personal/${session.person.id}` : '',
)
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
      params: { query: { words: words.value, team } },
    }),
  )
  if (read.ok) {
    // Agents have their own page.
    found.value = read.data.in_use.filter((one) => !one.agent)
    written.value = read.data.written.filter((one) => !one.agent)
    problem.value = undefined
  } else {
    problem.value = read
  }
}

async function start() {
  await navigateTo(skillPage(scope.value.trim() || ownScope.value, name.value, '/versions/1', team))
}

useWhenSignedIn(search)
</script>

<template>
  <ScrollPage :title="t('library.skills')">
    <p v-if="!team" class="text-sm">
      <ULink to="/skill-curator">{{ t('curator.title') }}</ULink>
    </p>
    <section class="space-y-3">
      <form class="flex gap-2" @submit.prevent="search">
        <UInput v-model="words" :aria-label="t('library.searchWords')" class="grow" />
        <UButton type="submit" color="neutral" variant="outline">{{ t('library.search') }}</UButton>
      </form>
      <ErrorNote v-if="problem" :text="problemText(problem)" />
      <p v-else-if="!found.length">{{ t('library.noSkills') }}</p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <li v-for="skill in found" :key="`${skill.scope} ${skill.name}`" class="py-2.5 text-sm">
          <ULink :to="skillPage(skill.scope, skill.name, '', team)" class="font-semibold">
            {{ skill.name }}
          </ULink>
          <span class="ml-2 text-sm text-muted">{{
            t('library.versionOf', {
              name: scopeName(skill.scope, session.person),
              version: numberText(skill.version),
            })
          }}</span>
          <p class="max-w-prose">{{ skill.description }}</p>
        </li>
      </ul>
    </section>
    <PageSection v-if="written.length" :title="t('library.writtenSkills')">
      <ul class="divide-y divide-default border-y border-default">
        <li v-for="skill in written" :key="`${skill.scope} ${skill.name}`" class="py-2 text-sm">
          <ULink :to="skillPage(skill.scope, skill.name, '', team)" class="font-semibold">
            {{ skill.name }}
          </ULink>
          <span class="ml-2 text-sm text-muted">
            {{
              t('library.versionOf', {
                name: scopeName(skill.scope, session.person),
                version: numberText(skill.version),
              })
            }},
            {{ stateWords(skill.state) }}
          </span>
        </li>
      </ul>
    </PageSection>
    <PageSection :title="t('library.newSkill')">
      <form class="flex flex-wrap gap-2" @submit.prevent="start">
        <UInput
          v-model="name"
          :aria-label="t('library.newSkillName')"
          :placeholder="t('library.name')"
        />
        <UInput
          v-if="!team"
          v-model="scope"
          :aria-label="t('library.newSkillScope')"
          :placeholder="ownScope"
        />
        <UButton type="submit" :disabled="!validName || !validScope">{{
          t('library.write')
        }}</UButton>
      </form>
      <p class="text-sm text-muted">
        {{ t('library.naming') }}
      </p>
      <p v-if="!team">
        {{ t('library.readySkills') }}
        <ULink to="/skill-import">{{ t('library.importSkills') }}</ULink>
      </p>
    </PageSection>
  </ScrollPage>
</template>
