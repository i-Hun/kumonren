<script setup lang="ts">
import type { components } from '~/types/api'
import type { Outcome } from '~/utils/outcome'

type Key = components['schemas']['Key']

const props = defineProps<{
  entry: Key
  busy: boolean
  /** Whether the person may change its limit and its notifications. */
  changeable: boolean
  /** One of somebody else, so it says whose it is. */
  managed?: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()

const api = useHub()
/** What the person is about to do and has to confirm. */
const chosen = ref<'revoke' | 'limit' | 'notify'>()
const newLimit = ref('')
const path = computed(() => ({ path: { id: props.entry.id } }))

const agent = computed(() => {
  const { agent, team } = props.entry
  if (agent) return team ? `${agent} in team ${team}` : agent
  if (team) return `the agent of team ${team}`
  return props.managed ? 'their own agent' : 'your own agent'
})

const owner = computed(() =>
  props.entry.owner.startsWith('team/')
    ? `Belongs to team ${props.entry.owner_name}.`
    : `Belongs to ${props.entry.owner_name}.`,
)

function day(time: string): string {
  return new Date(time).toLocaleDateString()
}

function chooseLimit() {
  chosen.value = 'limit'
  const { limit_micro: limit } = props.entry
  newLimit.value = limit === null ? '' : String(limit / 1_000_000)
}

async function setLimit() {
  const limitMicro = microdollars(newLimit.value)
  if (limitMicro === undefined) return
  const body = { limit_micro: limitMicro }
  const done = await props.change(() =>
    outcome(api.PUT('/api/v1/keys/{id}', { params: path.value, body })),
  )
  if (done) chosen.value = undefined
}

function revoke() {
  return props.change(() => outcome(api.DELETE('/api/v1/keys/{id}', { params: path.value })))
}
</script>

<template>
  <li class="space-y-3 py-2.5 text-sm">
    <div class="flex flex-wrap items-center gap-2">
      <div class="mb-1 basis-full">
        <span class="font-semibold text-highlighted">{{ entry.name }}</span>
        <p class="text-sm text-muted">
          <template v-if="managed">{{ owner }}</template>
          Asks {{ agent }}.
          {{ entry.state === 'works' ? 'Works until' : 'Ended on' }}
          {{ day(entry.expires_at) }}.
          <template v-if="entry.limit_micro !== null && entry.used_micro !== null">
            Spent {{ dollars(entry.used_micro) }} of {{ dollars(entry.limit_micro) }}.
            <span v-if="entry.used_micro >= entry.limit_micro * 0.8" class="text-error">
              The limit is {{ entry.used_micro >= entry.limit_micro ? '' : 'nearly ' }}used up.
            </span>
          </template>
          {{ entry.used_at ? `Last used on ${day(entry.used_at)}.` : 'Never used.' }}
        </p>
        <p class="text-sm text-muted">
          Its conversations are named <span class="font-mono">key-{{ entry.id }}-…</span>
        </p>
      </div>
      <UButton
        v-if="changeable"
        :aria-label="`Change the limit of ${entry.name}`"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="chooseLimit"
      >
        Change limit
      </UButton>
      <UButton
        v-if="changeable"
        :aria-label="`Notifications of ${entry.name}`"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="chosen = 'notify'"
      >
        Notifications
      </UButton>
      <UButton
        :aria-label="`Revoke ${entry.name}`"
        color="error"
        variant="outline"
        :disabled="busy"
        @click="chosen = 'revoke'"
      >
        Revoke
      </UButton>
    </div>
    <form v-if="chosen === 'limit'" class="flex gap-2" @submit.prevent="setLimit">
      <UInput v-model="newLimit" type="number" step="any" aria-label="New limit in dollars" />
      <UButton type="submit" :disabled="busy || microdollars(newLimit) === undefined">
        Save limit
      </UButton>
      <UButton color="neutral" variant="ghost" @click="chosen = undefined">Cancel</UButton>
    </form>
    <KeyNotifications v-if="chosen === 'notify'" :key-id="entry.id" :name="entry.name" />
    <div v-if="chosen === 'revoke'" class="flex gap-2">
      <p class="grow">The program stops at once, and the key cannot come back.</p>
      <UButton color="error" :disabled="busy" @click="revoke">Revoke for good</UButton>
      <UButton color="neutral" variant="ghost" @click="chosen = undefined">Cancel</UButton>
    </div>
  </li>
</template>
