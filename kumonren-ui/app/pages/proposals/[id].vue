<script setup lang="ts">
import type { components } from '~/types/api'

type Proposal = components['schemas']['SkillProposal']
type File = components['schemas']['SkillFile']

const route = useRoute()
const id = String(route.params.id)

const api = useHubApi()
const proposal = ref<Proposal & { files: File[] }>()
/** The files that it changes and the next version, for whoever writes the skill. */
const before = ref<File[]>()
const next = ref<number>()
const inUse = ref<number | null>(null)
const mayDecide = ref(false)
const answer = ref('')
const problem = ref('')
const busy = ref(false)

async function load() {
  const shown = await api.GET('/api/v1/skill-proposals/{id}', { params: { path: { id } } })
  if (!shown.data) {
    problem.value = problemText(shown.error, shown.response.status)
    return
  }
  proposal.value = shown.data
  const { name, scope, base } = shown.data
  const history = await api.GET('/api/v1/skills/{name}/history', {
    params: { path: { name }, query: { scope } },
  })
  if (!history.data) {
    // Whoever only sent it gets 403 or 404. Anything else is a failure.
    if (![403, 404].includes(history.response.status)) {
      problem.value = problemText(history.error, history.response.status)
    }
    return
  }
  inUse.value = history.data.in_use
  next.value = Math.max(0, ...history.data.versions.map((v) => v.version)) + 1
  const old = await api.GET('/api/v1/skills/{name}/versions/{version}', {
    params: { path: { name, version: base }, query: { scope } },
  })
  // Nobody should take a change without seeing what it replaces.
  if (!old.data) {
    problem.value = problemText(old.error, old.response.status)
    return
  }
  before.value = old.data.files
  mayDecide.value = history.data.may_publish
}

async function decide(decision: 'take' | 'decline') {
  busy.value = true
  problem.value = ''
  const { error, response } = await api.POST('/api/v1/skill-proposals/{id}/decision', {
    params: { path: { id } },
    body:
      decision === 'take' ? { decision, version: next.value } : { decision, answer: answer.value },
  })
  if (!response.ok) problem.value = problemText(error, response.status)
  await load()
  busy.value = false
}

onMounted(load)
</script>

<template>
  <SignedIn>
    <div class="space-y-4">
      <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
      <template v-if="proposal">
        <header>
          <h1 class="text-2xl font-semibold text-highlighted">A change to {{ proposal.name }}</h1>
          <p class="text-sm text-muted">
            From {{ proposal.from }} to {{ proposal.scope }}, changes version {{ proposal.base }}
          </p>
          <p>{{ proposal.note }}</p>
          <ULink :to="skillPage(proposal.scope, proposal.name)">Open the skill</ULink>
        </header>
        <p v-if="proposal.state === 'taken'">Taken as version {{ proposal.version }}.</p>
        <p v-else-if="proposal.state === 'declined'">Declined: {{ proposal.answer }}</p>
        <p v-else>Waiting for a decision.</p>
        <section class="space-y-2">
          <h2 class="text-lg font-semibold text-highlighted">Proposed</h2>
          <SkillFiles :files="proposal.files" />
        </section>
        <section v-if="before" class="space-y-2">
          <h2 class="text-lg font-semibold text-highlighted">Before</h2>
          <SkillFiles :files="before" />
        </section>
        <section v-if="proposal.state === 'waiting' && mayDecide" class="space-y-2">
          <p v-if="inUse !== null && inUse > proposal.base" class="text-warning">
            Version {{ inUse }} is in use now. A draft from this change drops what changed since
            version {{ proposal.base }}.
          </p>
          <UButton :loading="busy" @click="decide('take')">Take as version {{ next }}</UButton>
          <form class="flex gap-2" @submit.prevent="decide('decline')">
            <UInput v-model="answer" aria-label="Why not" placeholder="Why not" class="grow" />
            <UButton
              type="submit"
              color="error"
              variant="subtle"
              :loading="busy"
              :disabled="!answer.trim()"
            >
              Decline
            </UButton>
          </form>
        </section>
      </template>
    </div>
  </SignedIn>
</template>
