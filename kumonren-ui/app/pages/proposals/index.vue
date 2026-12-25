<script setup lang="ts">
import type { components } from '~/types/api'

type Proposal = components['schemas']['SkillProposal']

const api = useHubApi()
const proposals = ref<Proposal[]>()
const problem = ref('')

async function load() {
  const { data, error, response } = await api.GET('/api/v1/skill-proposals')
  if (data) proposals.value = data.proposals
  else problem.value = problemText(error, response.status)
}

onMounted(load)
</script>

<template>
  <SignedIn>
    <div class="space-y-3">
      <h1 class="text-2xl font-semibold text-highlighted">Proposed changes</h1>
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
    </div>
  </SignedIn>
</template>
