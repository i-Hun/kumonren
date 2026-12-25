<script setup lang="ts">
import type { Address } from '~/types/chat'
import { pathOf } from '~/utils/conversationApi'

const chat = useChatStore()
const agents = useAgents()
const personal = 'Personal agent'
const choices = computed(() => [
  { label: personal, value: personal },
  // A space in a name: no team can have the value of the personal agent.
  ...(agents.value?.teams ?? []).map((team) => ({ label: `Team ${team}`, value: team })),
])
const chosen = computed({
  get: () => chat.nextTeam ?? personal,
  set: (value) => (chat.nextTeam = value === personal ? null : value),
})
const address = computed<Address>(() => ({ team: chat.nextTeam, name: chat.nextName }))
const model = computed(() => chat.modelFor(address.value))
/** The files are already with the agent that they were attached for. */
const fixed = computed(
  () => chat.busy !== null || (chat.attached[pathOf(address.value)] ?? []).length > 0,
)
const nothing = { settled_micro: 0, held_micro: 0 }

useHead({ title: 'New conversation · Kumonren' })

// The store gives the next conversation a new name as soon as this one is stored.
async function open(sent: Address) {
  await navigateTo(pathOf(sent))
}
</script>

<template>
  <PageFrame title="New conversation">
    <div class="overflow-y-auto px-4 py-5 md:px-6">
      <div class="mx-auto grid min-h-full max-w-[46rem] content-center gap-5">
        <h2 class="text-2xl font-semibold text-balance text-highlighted">
          What should the agent do?
        </h2>
        <p class="text-muted">It asks you before it sends anything.</p>
      </div>
    </div>
    <footer class="px-3 pt-3 pb-2.5 md:px-6">
      <div class="mx-auto max-w-[46rem]">
        <MessageBox :address="address" draft="new" placeholder="Describe the task" @sent="open">
          <USelect
            v-if="choices.length > 1 || chat.nextTeam !== null"
            v-model="chosen"
            :items="choices"
            :disabled="fixed"
            variant="ghost"
            color="neutral"
            aria-label="Agent"
            class="max-w-full min-w-0"
          />
        </MessageBox>
        <StatusLine
          :model="agents?.models.length === 1 ? (model ?? '') : ''"
          :profile="agents && model === agents.model ? agents.profile : ''"
          :cost="nothing"
        />
      </div>
    </footer>
  </PageFrame>
</template>
