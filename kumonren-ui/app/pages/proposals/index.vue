<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { components } from '~/types/api'

type Proposal = components['schemas']['SkillProposal']

const api = useHub()
const proposals = ref<Proposal[]>()
const problem = shallowRef<Failure>()

async function load() {
  const read = await outcome(api.GET('/api/v1/skill-proposals'))
  if (read.ok) proposals.value = read.data.proposals
  else problem.value = read
}

useWhenSignedIn(() => {
  problem.value = undefined
  return load()
})
</script>

<template>
  <ScrollPage :title="t('library.proposals')">
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <p v-else-if="proposals && !proposals.length">{{ t('library.noProposal') }}</p>
    <ul v-else class="divide-y divide-default border-y border-default">
      <li v-for="proposal in proposals" :key="proposal.id" class="py-2.5 text-sm">
        <ULink :to="`/proposals/${proposal.id}`" class="font-semibold">
          {{ proposal.name }}
        </ULink>
        <UBadge class="ml-2">{{ stateWords(proposal.state) }}</UBadge>
        <p class="text-sm text-muted">
          {{ t('library.proposalScope', { from: proposal.from, scope: proposal.scope }) }}
        </p>
        <p class="max-w-prose">{{ proposal.note }}</p>
      </li>
    </ul>
  </ScrollPage>
</template>
