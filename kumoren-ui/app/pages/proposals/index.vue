<script setup lang="ts">
import type { components } from '~/types/api'

type Proposal = components['schemas']['SkillProposal']

const api = useHub()
const proposals = ref<Proposal[]>()
const problem = ref('')

async function load() {
  const read = await outcome(api.GET('/api/v1/skill-proposals'))
  if (read.ok) proposals.value = read.data.proposals
  else problem.value = problemText(read)
}

useWhenSignedIn(() => {
  problem.value = ''
  return load()
})
</script>

<template>
  <ScrollPage title="Proposed changes">
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <p v-else-if="proposals && !proposals.length">No change was proposed.</p>
    <ul v-else class="space-y-2">
      <li v-for="proposal in proposals" :key="proposal.id">
        <ULink :to="`/proposals/${proposal.id}`" class="font-semibold">
          {{ proposal.name }}
        </ULink>
        <UBadge color="neutral" variant="subtle" class="ml-2">{{ proposal.state }}</UBadge>
        <p class="text-sm text-muted">From {{ proposal.from }} to {{ proposal.scope }}</p>
        <p>{{ proposal.note }}</p>
      </li>
    </ul>
  </ScrollPage>
</template>
