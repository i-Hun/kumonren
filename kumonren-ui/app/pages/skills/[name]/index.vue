<script setup lang="ts">
// The same page shows a skill and an agent, which is kept like one.
definePageMeta({ alias: '/agents/:name' })

const route = useRoute()
const agent = route.path.startsWith('/agents/')
const page = agent ? agentPage : skillPage
const name = String(route.params.name)
const scope = String(route.query.scope ?? '')

const api = useHub()
const session = useSessionStore()
/** A person changes their own skill by writing it, not by a proposal. */
const own = computed(() => scope === `personal/${session.person?.id}`)
const inUse = ref<{
  version: number
  description: string
  files: { path: string; text: string }[]
}>()
const history = ref<{
  versions: { version: number; state: string; sha256: string }[]
  in_use: number | null
  moves: number
  may_publish: boolean
}>()
const problem = ref('')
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
    problem.value = problemText(all)
  }
  // "Not found" only says that no version is in use, when the person writes it.
  if (!used.ok && (used.status !== 404 || !all.ok)) {
    problem.value = problemText(used)
  }
}

async function putInUse(version: number) {
  if (!history.value) return
  busy.value = true
  problem.value = ''
  const done = await outcome(
    api.PUT('/api/v1/skills/{name}/in-use', {
      params: { path: { name }, query: { scope } },
      body: { version, moves: history.value.moves },
    }),
  )
  if (!done.ok) problem.value = problemText(done)
  await load()
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = ''
  return load()
})
</script>

<template>
  <ScrollPage :title="name">
    <p class="text-sm text-muted">{{ agent ? `Agent, ${scope}` : scope }}</p>
    <ErrorNote v-if="problem" :text="problem" />
    <PageSection v-if="inUse" :title="`In use: version ${inUse.version}`">
      <p class="max-w-prose">{{ inUse.description }}</p>
      <SkillFiles :files="inUse.files" />
      <UButton
        v-if="!own"
        :to="skillPage(scope, name, '/propose')"
        color="neutral"
        variant="outline"
      >
        Propose a change
      </UButton>
    </PageSection>
    <p v-else-if="history">No version is in use.</p>
    <PageSection v-if="history" title="Versions">
      <ul class="divide-y divide-default border-y border-default">
        <li
          v-for="v in history.versions"
          :key="v.version"
          class="flex items-center gap-2 py-2 text-sm"
        >
          <ULink :to="page(scope, name, `/versions/${v.version}`)"> Version {{ v.version }} </ULink>
          <UBadge>{{ stateWords(v.state) }}</UBadge>
          <UBadge v-if="v.version === history.in_use">in use</UBadge>
          <UButton
            v-else-if="v.state === 'published' && history.may_publish"
            size="xs"
            color="neutral"
            variant="outline"
            :loading="busy"
            @click="putInUse(v.version)"
          >
            Put in use
          </UButton>
        </li>
      </ul>
      <UButton v-if="!open" :to="page(scope, name, `/versions/${next}`)">
        Write version {{ next }}
      </UButton>
    </PageSection>
    <SkillAccess v-if="history" :scope="scope" :name="name" :may-publish="history.may_publish" />
  </ScrollPage>
</template>
