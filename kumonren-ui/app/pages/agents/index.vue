<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { components } from '~/types/api'

const { team = undefined } = defineProps<{ team?: string }>()
const api = useHub()
const session = useSessionStore()
const personal = team ? undefined : useWrittenAgents(() => null)
const cards = computed(() => personal?.cards.value)
const listProblem = computed(() => personal?.problem.value)
const found = shallowRef<components['schemas']['SkillInUse'][]>()
const written = ref<{ scope: string; name: string; version: number; state: string }[]>([])
const problem = shallowRef<Failure>()
const name = ref('')
const scope = ref('')
const templates = ref<components['schemas']['AgentTemplate'][]>([])
/** A template is named like an agent, so this is none of them. */
const empty = ' * '
const template = ref(empty)
/** Without the templates the lists and the empty file still work. */
const noTemplates = shallowRef<Failure>()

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

const starts = computed(() => [
  { label: t('library.emptyTemplate'), value: empty },
  ...templates.value.map(({ name }) => ({ label: name, value: name })),
])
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
  noTemplates.value = read.ok ? undefined : read
}

async function load() {
  // Only the skill registry also lists unpublished drafts that the person writes.
  written.value = []
  const read = await outcome(api.GET('/api/v1/skills', { params: { query: { team } } }))
  if (read.ok) {
    if (team) found.value = read.data.in_use.filter((one) => one.agent)
    written.value = read.data.written.filter((one) => one.agent)
    problem.value = undefined
  } else {
    problem.value = read
  }
  await loadTemplates()
}

async function start() {
  const page = agentPage(scope.value.trim() || ownScope.value, name.value, '/versions/1', team)
  const query = chosen.value ? { ...page.query, template: chosen.value.name } : page.query
  await navigateTo({ ...page, query })
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('library.agents')">
    <section class="space-y-3">
      <ErrorNote v-if="problem" :text="problemText(problem)" />
      <ErrorNote
        v-if="listProblem"
        :text="listProblem"
        :actions="[{ label: t('library.readAgain'), onClick: () => personal?.reload() }]"
      />
      <p v-else-if="cards?.length === 0 || found?.length === 0">{{ t('library.noAgents') }}</p>
      <ul v-if="found?.length" class="divide-y divide-default border-y border-default">
        <li v-for="one in found" :key="one.name" class="py-2.5 text-sm">
          <ULink :to="agentPage(one.scope, one.name, '', team)" class="font-semibold">
            {{ one.name }}
          </ULink>
          <span class="ml-2 text-sm text-muted">{{
            t('library.versionOf', {
              name: scopeName(one.scope, session.person),
              version: numberText(one.version),
            })
          }}</span>
          <p class="max-w-prose">{{ one.description }}</p>
        </li>
      </ul>
      <p v-if="cards?.length" class="max-w-prose text-sm text-muted">
        {{ t('library.agentAccess') }}
      </p>
      <ul v-if="cards?.length" class="divide-y divide-default border-y border-default">
        <li v-for="one in cards" :key="one.agent" class="py-2.5 text-sm">
          <ULink
            v-if="one.may_invoke || one.may_edit"
            :to="agentPage(one.scope, one.name)"
            class="font-semibold"
            >{{ one.name }}</ULink
          >
          <span v-else class="font-semibold">{{ one.name }}</span>
          <span class="ml-2 text-sm text-muted">{{ scopeName(one.scope, session.person) }}</span>
          <span v-if="one.may_invoke" class="ml-2">{{ t('library.canInvoke') }}</span>
          <span v-if="one.may_edit" class="ml-2">{{ t('library.canEdit') }}</span>
          <span v-if="one.retired" class="ml-2">{{ t('library.retired') }}</span>
          <span v-else-if="!one.may_invoke && !one.may_edit" class="ml-2">{{
            t('library.visibleOnly')
          }}</span>
          <p class="max-w-prose">{{ one.description }}</p>
        </li>
      </ul>
    </section>
    <PageSection v-if="written.length" :title="t('library.writtenAgents')">
      <ul class="divide-y divide-default border-y border-default">
        <li v-for="one in written" :key="`${one.scope} ${one.name}`" class="py-2 text-sm">
          <ULink :to="agentPage(one.scope, one.name, '', team)" class="font-semibold">
            {{ one.name }}
          </ULink>
          <span class="ml-2 text-sm text-muted">
            {{
              t('library.versionOf', {
                name: scopeName(one.scope, session.person),
                version: numberText(one.version),
              })
            }},
            {{ stateWords(one.state) }}
          </span>
        </li>
      </ul>
    </PageSection>
    <PageSection :title="t('library.newAgent')">
      <form class="flex flex-wrap gap-2" @submit.prevent="start">
        <UInput
          v-model="name"
          :aria-label="t('library.newAgentName')"
          :placeholder="t('library.name')"
        />
        <UInput
          v-if="!team"
          v-model="scope"
          :aria-label="t('library.newAgentScope')"
          :placeholder="ownScope"
        />
        <USelect
          v-if="templates.length"
          v-model="template"
          :items="starts"
          :aria-label="t('library.startFrom')"
          class="min-w-40"
        />
        <UButton type="submit" :disabled="!validName || !validScope">{{
          t('library.write')
        }}</UButton>
      </form>
      <p v-if="chosen" class="max-w-prose text-sm">{{ chosen.description }}</p>
      <ErrorNote v-if="noTemplates" :text="problemText(noTemplates)" />
      <p class="text-sm text-muted">
        {{ t('library.naming') }}
      </p>
    </PageSection>
  </ScrollPage>
</template>
