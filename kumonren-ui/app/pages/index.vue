<script setup lang="ts">
import type { Address } from '~/types/chat'
import { pathOf } from '~/utils/conversationApi'
import { dollars } from '~/utils/money'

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
useHead({ title: 'New conversation · Kumonren' })

/** What the setting of this installation means for the person (ADR-0079). */
const asking = {
  full: 'It sends and changes things through connected services without asking you first.',
  reversible:
    'It asks you before anything that cannot be undone through a connected service, such as sending.',
  read: 'It asks you before it sends or changes anything through a connected service.',
}

// The store gives the next conversation a new name as soon as this one is stored.
async function open(sent: Address) {
  await navigateTo(pathOf(sent))
}
</script>

<template>
  <PageFrame title="New conversation" bare>
    <div class="grid content-center overflow-y-auto px-4 py-5 md:px-8">
      <div class="w-full max-w-talk">
        <BrandMark large class="mb-6" />
        <h1 class="text-3xl font-bold text-balance text-highlighted">What should the agent do?</h1>
        <p v-if="agents" class="mt-2 text-muted">{{ asking[agents.autonomy] }}</p>
        <SpendWarnings class="mt-4" />
      </div>
    </div>
    <footer class="px-3 pb-3 md:px-8 md:pb-5">
      <div class="max-w-talk">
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
        <p class="flex flex-wrap gap-x-4 px-1 pt-2 text-sm text-muted tabular-nums">
          <span v-if="agents?.models.length === 1" class="mr-auto wrap-anywhere">{{ model }}</span>
          <span v-if="agents && model === agents.model && agents.profile">
            Profile: {{ agents.profile }}
          </span>
          <span class="ml-auto" title="Cost of the conversation">{{ dollars(0) }}</span>
        </p>
      </div>
    </footer>
  </PageFrame>
</template>
