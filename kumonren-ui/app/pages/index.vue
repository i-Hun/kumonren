<script setup lang="ts">
import type { Address } from '~/types/chat'
import { pathOf } from '~/utils/conversationApi'
import { t } from '~/utils/i18n'
import { dollars } from '~/utils/money'

const chat = useChatStore()
const agents = useAgents()
// A space in a name: no team can have the value of the personal agent.
const personal = ' '
const choices = computed(() => [
  { label: t('chat.personalAgent'), value: personal },
  ...(agents.value?.teams ?? []).map((team) => ({ label: t('chat.team', { team }), value: team })),
])
const chosen = computed({
  get: () => chat.nextTeam ?? personal,
  set: (value) => (chat.nextTeam = value === personal ? null : value),
})
const address = computed<Address>(() => ({ team: chat.nextTeam, name: chat.nextName }))
const model = computed(() => chat.modelFor(address.value))
/** A conversation must not start with the stand-in of an installation. */
const { setup } = useSetup()
const unconnected = computed(() => setup.value?.connected === false)
/** The files are already with the agent that they were attached for. */
const fixed = computed(
  () => chat.busy !== null || (chat.attached[pathOf(address.value)] ?? []).length > 0,
)
useHead({ title: () => `${t('chat.newConversation')} · Kumonren` })

// The store gives the next conversation a new name as soon as this one is stored.
async function open(sent: Address) {
  await navigateTo(pathOf(sent))
}
</script>

<template>
  <PageFrame :title="t('chat.newConversation')" bare>
    <div class="grid content-center overflow-y-auto px-4 py-5 md:px-8">
      <div class="w-full max-w-talk">
        <BrandMark large class="mb-6" />
        <h1 class="text-3xl font-bold text-balance text-highlighted">{{ t('chat.goal') }}</h1>
        <StartAutonomy v-if="agents" :level="agents.autonomy" :team="chat.nextTeam" class="mt-2" />
        <SpendWarnings class="mt-4" />
        <div v-if="unconnected" class="mt-4 space-y-2">
          <p>{{ t('setup.connectHint') }}</p>
          <UButton to="/setup">{{ t('setup.connect') }}</UButton>
        </div>
      </div>
    </div>
    <footer v-if="!unconnected" class="px-3 pb-3 md:px-8 md:pb-5">
      <div class="max-w-talk">
        <MessageBox
          :address="address"
          draft="new"
          :placeholder="t('chat.describeTask')"
          @sent="open"
        >
          <USelect
            v-if="choices.length > 1 || chat.nextTeam !== null"
            v-model="chosen"
            :items="choices"
            :disabled="fixed"
            variant="ghost"
            color="neutral"
            :aria-label="t('chat.agent')"
            class="max-w-full min-w-0"
          />
        </MessageBox>
        <p class="flex flex-wrap gap-x-4 px-1 pt-2 text-sm text-muted tabular-nums">
          <span v-if="agents?.models.length === 1" class="mr-auto wrap-anywhere">{{ model }}</span>
          <span v-if="agents && model === agents.model && agents.profile">
            {{ t('chat.profile', { profile: agents.profile }) }}
          </span>
          <span class="ml-auto" :title="t('chat.cost')">{{ dollars(0) }}</span>
        </p>
      </div>
    </footer>
  </PageFrame>
</template>
