<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import { useSkillVersion } from '~/utils/keepSkill'
import type { Failure } from '~/utils/outcome'
import type { paths } from '~/types/api'
// The same screen shows a skill and an agent, which is kept like one.

const route = useRoute()
const team = typeof route.params.team === 'string' ? route.params.team : undefined
const agent = /^\/(?:teams\/[^/]+\/)?agents\//.test(route.path)
const page = agent ? agentPage : skillPage
const name = String(route.params.name)
const scope = team ? `team/${team}` : String(route.query.scope ?? '')

const api = useHub()
const session = useSessionStore()
/** A person changes their own skill by writing it, not by a proposal. */
const own = computed(() => scope === `personal/${session.person?.id}`)
const owner = computed(() => scopeName(scope, session.person))
const inUse = ref<{
  version: number
  description: string
  files: { path: string; text: string }[]
}>()
const history =
  ref<
    paths['/api/v1/skills/{name}/history']['get']['responses'][200]['content']['application/json']
  >()
const problem = shallowRef<Failure>()
const busy = ref(false)

const open = computed(() =>
  history.value?.versions.find((v) => v.state === 'draft' || v.state === 'in_review'),
)
const next = computed(
  () => Math.max(0, ...(history.value?.versions.map((v) => v.version) ?? [])) + 1,
)

async function load() {
  const at = { params: { path: { name }, query: { scope } } }
  const used = await outcome(api.GET('/api/v1/skills/{name}', at))
  inUse.value = used.ok ? used.data : undefined
  // Whoever only uses a skill sees no history.
  const all = await outcome(api.GET('/api/v1/skills/{name}/history', at))
  history.value = all.ok ? all.data : undefined
  // Whoever only uses the skill gets 403 or 404. Anything else is a failure.
  if (!all.ok && ![403, 404].includes(all.status)) {
    problem.value = all
  }
  // "Not found" only says that no version is in use, when the person writes it.
  if (!used.ok && (used.status !== 404 || !all.ok)) {
    problem.value = used
  }
}

async function changeRelease(
  version: number,
  archive?: { resource_id: string; moves: number; archive_revision: number },
) {
  if (!history.value || typeof history.value.resource_id !== 'string') return
  busy.value = true
  problem.value = undefined
  const params = { path: { name }, query: { scope } }
  const body = { version, moves: history.value.moves, resource_id: history.value.resource_id }
  const done = await outcome(
    archive
      ? api.PUT('/api/v1/skills/{name}/history/archive-creation', {
          params,
          body: { ...body, ...archive },
        })
      : useSkillVersion(api, { scope, name }, body),
  )
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = undefined
  return load()
})
</script>

<template>
  <ScrollPage :title="name">
    <p class="text-sm text-muted">
      {{ agent ? t('library.agentScope', { scope: owner }) : owner }}
    </p>
    <UBadge v-if="history?.retired" color="warning">{{ t('library.retired') }}</UBadge>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <SkillCurator v-if="!agent && scope" :scope="scope" :name="name" :scoped="!!team" />
    <PageSection
      v-if="inUse"
      :title="t('library.usedVersion', { version: numberText(inUse.version) })"
    >
      <p class="max-w-prose">{{ inUse.description }}</p>
      <SkillFiles :files="inUse.files" />
      <UButton
        v-if="!own"
        :to="team ? page(scope, name, '/propose', team) : skillPage(scope, name, '/propose')"
        color="neutral"
        variant="outline"
      >
        {{ t('library.proposeChange') }}
      </UButton>
    </PageSection>
    <p v-else-if="history">{{ t('library.noVersion') }}</p>
    <PageSection v-if="history" :title="t('library.versions')">
      <ul class="divide-y divide-default border-y border-default">
        <li
          v-for="v in history.versions"
          :key="v.version"
          class="flex items-center gap-2 py-2 text-sm"
        >
          <ULink :to="page(scope, name, `/versions/${v.version}`, team)">
            {{ t('library.version', { version: numberText(v.version) }) }}
          </ULink>
          <UBadge>{{ stateWords(v.state) }}</UBadge>
          <UBadge v-if="v.version === history.in_use">{{ t('library.inUse') }}</UBadge>
          <UButton
            v-else-if="
              v.state === 'published' &&
              history.may_publish &&
              typeof history.resource_id === 'string'
            "
            size="xs"
            color="neutral"
            variant="outline"
            :loading="busy"
            @click="changeRelease(v.version)"
          >
            {{ t('library.putInUse') }}
          </UButton>
        </li>
      </ul>
      <UButton v-if="!open" :to="page(scope, name, `/versions/${next}`, team)">
        {{ t('library.writeVersion', { version: numberText(next) }) }}
      </UButton>
    </PageSection>
    <VersionChanges
      v-if="history"
      :scope="scope"
      :name="name"
      :retirable="agent"
      :history="history"
      :moving="busy"
      @changed="load"
      @put-in-use="changeRelease"
      @archive-creation="changeRelease"
    />
    <SkillAccess v-if="history" :scope="scope" :name="name" :may-publish="history.may_publish" />
  </ScrollPage>
</template>
