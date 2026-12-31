<script setup lang="ts">
import { language, t } from '~/utils/i18n'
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
  /** Shows the key without a way to end it. */
  readonly?: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()

const api = useHub()
/** What the person is about to do and has to confirm. */
const chosen = ref<'revoke' | 'limit' | 'notify'>()
const newLimit = ref('')
const path = computed(() => ({ path: { id: props.entry.id } }))

const agent = computed(() => {
  const { agent, team } = props.entry
  if (agent) return team ? t('admin.agentInTeam', { agent, team }) : agent
  if (team) return t('admin.teamAgent', { team })
  return props.managed ? t('admin.theirAgent') : t('admin.yourAgent')
})

const owner = computed(() =>
  props.entry.owner.startsWith('team/')
    ? t('admin.teamOwner', { name: props.entry.owner_name })
    : t('admin.personOwner', { name: props.entry.owner_name }),
)

function day(time: string): string {
  return new Date(time).toLocaleDateString(language())
}

function chooseLimit() {
  chosen.value = 'limit'
  newLimit.value = dollarInput(props.entry.limit_micro)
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
          {{ t('admin.asksAgent', { agent }) }}
          {{
            entry.state === 'works'
              ? t('admin.worksUntil', { date: day(entry.expires_at) })
              : t('admin.endedOn', { date: day(entry.expires_at) })
          }}
          <template v-if="entry.limit_micro !== null && entry.used_micro !== null">
            {{
              t('admin.spent', {
                used: dollars(entry.used_micro),
                limit: dollars(entry.limit_micro),
              })
            }}
            <span v-if="entry.used_micro >= entry.limit_micro * 0.8" class="text-error">
              {{
                entry.used_micro >= entry.limit_micro ? t('admin.limitGone') : t('admin.nearLimit')
              }}
            </span>
          </template>
          {{
            entry.used_at ? t('admin.lastUsed', { date: day(entry.used_at) }) : t('admin.neverUsed')
          }}
        </p>
        <p class="text-sm text-muted">
          {{ t('admin.conversationNames') }} <span class="font-mono">key-{{ entry.id }}-…</span>
        </p>
      </div>
      <UButton
        v-if="changeable"
        :aria-label="t('admin.changeKeyLimit', { name: entry.name })"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="chooseLimit"
      >
        {{ t('admin.changeLimit') }}
      </UButton>
      <UButton
        v-if="changeable"
        :aria-label="t('admin.keyNotifications', { name: entry.name })"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="chosen = 'notify'"
      >
        {{ t('admin.notifications') }}
      </UButton>
      <UButton
        v-if="!readonly"
        :aria-label="t('admin.revokeKey', { name: entry.name })"
        color="error"
        variant="outline"
        :disabled="busy"
        @click="chosen = 'revoke'"
      >
        {{ t('admin.revoke') }}
      </UButton>
    </div>
    <form v-if="chosen === 'limit'" class="flex gap-2" @submit.prevent="setLimit">
      <UInput v-model="newLimit" inputmode="decimal" :aria-label="t('admin.newLimit')" />
      <UButton type="submit" :disabled="busy || microdollars(newLimit) === undefined">
        {{ t('admin.saveLimit') }}
      </UButton>
      <UButton color="neutral" variant="ghost" @click="chosen = undefined">{{
        t('admin.cancel')
      }}</UButton>
    </form>
    <KeyNotifications v-if="chosen === 'notify'" :key-id="entry.id" :name="entry.name" />
    <div v-if="chosen === 'revoke'" class="flex gap-2">
      <p class="grow">{{ t('admin.revokeHint') }}</p>
      <UButton color="error" :disabled="busy" @click="revoke">{{
        t('admin.revokeForever')
      }}</UButton>
      <UButton color="neutral" variant="ghost" @click="chosen = undefined">{{
        t('admin.cancel')
      }}</UButton>
    </div>
  </li>
</template>
