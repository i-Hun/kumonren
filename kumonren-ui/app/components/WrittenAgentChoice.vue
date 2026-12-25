<script setup lang="ts">
import type { Address, WrittenAgent } from '~/types/chat'
import { pathOf } from '~/utils/conversationApi'

/** Which written agent answers in a new conversation, if any. */
const { address } = defineProps<{ address: Address }>()

const chat = useChatStore()
const api = useHub()
/** A written agent is named `scope/name`, so this is none of them. */
const none = 'none'
const agents = ref<WrittenAgent[]>([])
const path = computed(() => pathOf(address))

const items = computed(() => [
  { label: 'No written agent', value: none },
  ...agents.value.map((one) => ({
    // Two scopes may have an agent of one name.
    label: agents.value.some((other) => other !== one && other.name === one.name)
      ? `${one.name} (${one.scope})`
      : one.name,
    value: one.agent,
  })),
])
const chosen = computed({
  get: () => chat.writtenChoices.get(path.value) ?? none,
  set: (value) => {
    if (value === none) chat.writtenChoices.delete(path.value)
    else chat.writtenChoices.set(path.value, value)
  },
})

async function load() {
  const { team } = address
  const query = team === null ? {} : { team }
  const read = await outcome(api.GET('/api/v1/written-agents', { params: { query } }))
  // Another team was chosen meanwhile.
  if (team !== address.team) return
  // Without the list the conversation goes on without a written agent, and
  // the agent that was chosen stays chosen.
  agents.value = read.ok ? read.data.agents : []
  if (read.ok && !agents.value.some((one) => one.agent === chosen.value)) chosen.value = none
}

watch(() => address.team, load)
useWhenSignedIn(load)
</script>

<template>
  <USelect
    v-if="agents.length"
    v-model="chosen"
    :items="items"
    :disabled="chat.busy !== null"
    variant="ghost"
    color="neutral"
    aria-label="Written agent"
    class="max-w-full min-w-0"
  />
</template>
