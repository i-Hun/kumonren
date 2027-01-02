<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { components } from '~/types/api'

type Proposal = components['schemas']['SkillProposal']
type File = components['schemas']['SkillFile']

const route = useRoute()
const id = String(route.params.id)

const api = useHub()
const session = useSessionStore()
const proposal = ref<Proposal & { files: File[] }>()
const names = ref(new Map<string, string>())
const called = (scope: string) => scopeName(scope, session.person, names.value)
/** The files that it changes and the next version, for whoever writes the skill. */
const before = ref<File[]>()
const next = ref<number>()
const inUse = ref<number | null>(null)
const mayDecide = ref(false)
const answer = ref('')
const problem = shallowRef<Failure>()
const busy = ref(false)

async function load() {
  const shown = await outcome(api.GET('/api/v1/skill-proposals/{id}', { params: { path: { id } } }))
  if (!shown.ok) {
    problem.value = shown
    return
  }
  proposal.value = shown.data
  names.value = new Map(shown.data.people.map((one) => [one.id, one.name]))
  const { name, scope, base } = shown.data
  const history = await outcome(
    api.GET('/api/v1/skills/{name}/history', {
      params: { path: { name }, query: { scope } },
    }),
  )
  if (!history.ok) {
    // Whoever only sent it gets 403 or 404. Anything else is a failure.
    if (![403, 404].includes(history.status)) {
      problem.value = history
    }
    return
  }
  inUse.value = history.data.in_use
  next.value = Math.max(0, ...history.data.versions.map((v) => v.version)) + 1
  const old = await outcome(
    api.GET('/api/v1/skills/{name}/versions/{version}', {
      params: { path: { name, version: base }, query: { scope } },
    }),
  )
  // Nobody should take a change without seeing what it replaces.
  if (!old.ok) {
    problem.value = old
    return
  }
  before.value = old.data.files
  mayDecide.value = history.data.may_publish
}

async function decide(decision: 'take' | 'decline') {
  busy.value = true
  problem.value = undefined
  const done = await outcome(
    api.POST('/api/v1/skill-proposals/{id}/decision', {
      params: { path: { id } },
      body:
        decision === 'take'
          ? { decision, version: next.value }
          : { decision, answer: answer.value },
    }),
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
  <ScrollPage
    :title="proposal ? t('library.changeTo', { name: proposal.name }) : t('library.proposedChange')"
  >
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <template v-if="proposal">
      <header>
        <p class="text-sm text-muted">
          {{
            t('library.proposalFrom', {
              from: called(proposal.from),
              scope: called(proposal.scope),
              version: numberText(proposal.base),
            })
          }}
        </p>
        <p class="max-w-prose">{{ proposal.note }}</p>
        <ULink :to="skillPage(proposal.scope, proposal.name)">{{ t('library.openSkill') }}</ULink>
      </header>
      <p v-if="proposal.state === 'taken'">
        {{ t('library.takenVersion', { version: numberText(proposal.version!) }) }}
      </p>
      <p v-else-if="proposal.state === 'declined'">
        {{ t('library.declinedReason', { answer: proposal.answer }) }}
      </p>
      <p v-else>{{ t('library.waitingDecision') }}</p>
      <PageSection :title="t('library.proposed')">
        <SkillFiles :files="proposal.files" />
      </PageSection>
      <PageSection v-if="before" :title="t('library.before')">
        <SkillFiles :files="before" />
      </PageSection>
      <section v-if="proposal.state === 'waiting' && mayDecide" class="space-y-2">
        <p v-if="inUse !== null && inUse > proposal.base" class="font-semibold">
          <UIcon name="i-lucide-info" class="mr-1.5 inline-block size-5 align-text-bottom" />
          {{
            t('library.newerVersion', {
              version: numberText(inUse),
              base: numberText(proposal.base),
            })
          }}
        </p>
        <UButton :loading="busy" @click="decide('take')">{{
          t('library.takeAsVersion', { version: numberText(next!) })
        }}</UButton>
        <form class="flex gap-2" @submit.prevent="decide('decline')">
          <UInput
            v-model="answer"
            :aria-label="t('library.whyNot')"
            :placeholder="t('library.whyNot')"
            class="grow"
          />
          <UButton
            type="submit"
            color="neutral"
            variant="outline"
            :loading="busy"
            :disabled="!answer.trim()"
          >
            {{ t('library.decline') }}
          </UButton>
        </form>
      </section>
    </template>
  </ScrollPage>
</template>
