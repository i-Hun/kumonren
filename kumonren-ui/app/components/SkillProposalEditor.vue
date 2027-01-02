<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
const route = useRoute()
const team = typeof route.params.team === 'string' ? route.params.team : undefined
const agent = /^\/teams\/[^/]+\/agents\//.test(route.path)
const name = String(route.params.name)
const scope = team ? `team/${team}` : String(route.query.scope ?? '')
const page = agent ? agentPage : skillPage

const api = useHub()
const session = useSessionStore()
/** One id for these words, so a repeat after a lost answer sends nothing
 * twice. */
let id = randomId()
const base = ref<number>()
const files = ref<{ path: string; text: string }[]>([])
const from = ref('')
const note = ref('')
const problem = shallowRef<Failure>()
const findings = ref<{ file: string; code: string; detail: string }[]>([])
const busy = ref(false)
const submitted = ref(false)
let left = false
onBeforeUnmount(() => (left = true))

const ownScope = computed(() => (session.person ? `personal/${session.person.id}` : ''))

async function load() {
  const read = await outcome(
    api.GET('/api/v1/skills/{name}', {
      params: { path: { name }, query: { scope } },
    }),
  )
  if (read.ok) {
    base.value = read.data.version
    files.value = read.data.files
  } else {
    problem.value = read
  }
}

async function send() {
  if (base.value === undefined) return
  busy.value = true
  problem.value = undefined
  findings.value = []
  const sent = await outcome(
    api.PUT('/api/v1/skill-proposals/{id}', {
      params: { path: { id } },
      body: {
        scope,
        name,
        from: from.value.trim() || ownScope.value,
        base: base.value,
        files: files.value,
        note: note.value,
      },
    }),
  )
  if (left) return
  if (sent.ok) {
    if (team) submitted.value = true
    else await navigateTo(`/proposals/${id}`)
  } else {
    problem.value = sent
    findings.value = sent.findings ?? []
    if (sent.status === 409) id = randomId()
  }
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = undefined
  // Not over the text that the person has changed.
  if (base.value === undefined) return load()
})
</script>

<template>
  <ScrollPage :title="t('library.proposeTo', { name })">
    <header>
      <p class="text-sm text-muted">{{ scopeName(scope, session.person) }}</p>
      <ULink :to="page(scope, name, '', team)">
        {{ t(agent ? 'library.backAgent' : 'library.backSkill') }}
      </ULink>
    </header>
    <p v-if="submitted" role="status">{{ t('library.waitingDecision') }}</p>
    <form v-else-if="base !== undefined" class="space-y-4" @submit.prevent="send">
      <fieldset :disabled="busy">
        <SkillEditor v-model="files" />
      </fieldset>
      <UInput
        v-model="note"
        :aria-label="t('library.reason')"
        :placeholder="t('library.reasonHint')"
        class="w-full"
      />
      <UInput
        v-model="from"
        :aria-label="t('library.proposer')"
        :placeholder="scopeName(ownScope, session.person)"
        class="w-full"
      />
      <UButton type="submit" :loading="busy" :disabled="!note.trim()">{{
        t('library.sendProposal')
      }}</UButton>
    </form>
    <SkillFindings :findings="findings" />
    <ErrorNote v-if="problem" :text="problemText(problem)" />
  </ScrollPage>
</template>
