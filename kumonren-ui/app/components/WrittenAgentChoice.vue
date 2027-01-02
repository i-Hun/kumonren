<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Address } from '~/types/chat'
import { pathOf } from '~/utils/conversationApi'

/** Until the first send the choice belongs to the draft, then to the conversation. */
const { address, started } = defineProps<{ address: Address; started: boolean }>()

const chat = useChatStore()
const session = useSessionStore()
const { cards, invokable, problem, reload } = useWrittenAgents(() => address.team)
watch(() => chat.writtenRevision, reload)
/** A written agent is named `scope/name`, so this is none of them. */
const none = 'none'
const path = computed(() => pathOf(address))

const chosen = computed<string>({
  get: () => (started ? chat.conversation?.agent : chat.writtenChoices.get(path.value)) ?? none,
  set: (value) => {
    if (fixed.value || (value !== none && !selectable.value.some((one) => one.agent === value)))
      return
    if (started) void chat.changeAgent(value === none ? null : value)
    else if (value === none) chat.writtenChoices.delete(path.value)
    else chat.writtenChoices.set(path.value, value)
  },
})

function isPersonal(agent: string) {
  return agent.startsWith('personal/') || agent.startsWith('person/')
}

const fixed = computed(() => started && isPersonal(chosen.value))
const selectable = computed(() =>
  started ? invokable.value.filter((one) => !isPersonal(one.agent)) : invokable.value,
)
const offerNew = computed(
  () => started && (fixed.value || invokable.value.some((one) => isPersonal(one.agent))),
)

const unavailable = computed(
  () => chosen.value !== none && !invokable.value.some((one) => one.agent === chosen.value),
)
/** A turn that began before its agent was retired still takes corrections. */
const finishing = computed(
  () =>
    started &&
    !!chat.liveTurn &&
    !!cards.value?.some((one) => one.agent === chosen.value && one.retired),
)
// Never send to the base agent in place of an unavailable choice without asking.
const blocked = computed(() => unavailable.value && !finishing.value)
const items = computed(() => {
  const choices = selectable.value.map((one) => ({
    // Two scopes may have an agent of one name.
    label: invokable.value.some((other) => other !== one && other.name === one.name)
      ? `${one.name} (${scopeName(one.scope, session.person)})`
      : one.name,
    value: one.agent,
  }))
  const base = { label: t('library.noAgent'), value: none }
  if (!unavailable.value) return [base, ...choices]
  const current = {
    label: t('library.unavailableAgent', {
      agent: agentWords(chosen.value),
    }),
    value: chosen.value,
    disabled: true,
  }
  return [base, current, ...choices]
})
const available = computed(() => !fixed.value && items.value.length > 1)
defineExpose({ available, blocked })
</script>

<template>
  <ErrorNote
    v-if="problem"
    quiet
    :text="problem"
    :actions="[{ label: t('library.readAgain'), onClick: reload }]"
  />
  <ULink v-if="offerNew" to="/" class="text-sm">
    {{ t('library.chooseAgentInNewConversation') }}
  </ULink>
  <USelect
    v-if="available"
    v-model="chosen"
    :items="items"
    :disabled="chat.busy !== null || (started && !!chat.liveTurn)"
    variant="ghost"
    color="neutral"
    :aria-label="t('library.writtenAgent')"
    class="max-w-full min-w-0"
  />
</template>
