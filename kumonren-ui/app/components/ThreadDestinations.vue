<script setup lang="ts">
/** The threads where the output of teams may be posted, for an administrator. */
import { t } from '~/utils/i18n'
import type { Failure, Outcome } from '~/utils/outcome'
import { destinationText, type ThreadDestination } from '~/utils/threadDestinations'

const api = useHub()
const session = useSessionStore()
const found = ref<ThreadDestination[]>()
const channels = ref<{ label: string; value: string }[]>([])
const teams = ref<string[]>([])
const channel = ref<string>()
const thread = ref('')
const team = ref<string>()
const problem = shallowRef<Failure>()
const busy = ref(false)
const valid = computed(() => !!channel.value && !!team.value && thread.value.trim() !== '')

async function load() {
  if (!session.reviews) return
  const read = await outcome(api.GET('/api/v1/thread-destinations'))
  if (!read.ok) {
    problem.value ??= read
    return
  }
  // A hub without shared channels has nothing to choose from.
  const shared = await outcome(api.GET('/api/v1/shared-chats'))
  if (shared.ok)
    channels.value = shared.data.channels
      .filter((one) => one.chat === 'Mattermost' || one.chat === 'Slack')
      .map((one) => ({ label: `${one.name} (${one.chat})`, value: one.id }))
  else if (shared.status !== 404) problem.value ??= shared
  const known = await outcome(api.GET('/api/v1/teams'))
  if (known.ok) teams.value = known.data.teams
  else problem.value ??= known
  found.value = read.data.destinations
}

async function change(send: () => Promise<Outcome<unknown>>) {
  busy.value = true
  problem.value = undefined
  const done = await send()
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
  return done.ok
}

async function add() {
  if (!valid.value || busy.value) return
  const body = { channel: channel.value!, thread: thread.value.trim(), team: team.value! }
  if (await change(() => outcome(api.POST('/api/v1/thread-destinations', { body }))))
    thread.value = ''
}

const remove = (id: string) =>
  change(() =>
    outcome(api.DELETE('/api/v1/thread-destinations/{id}', { params: { path: { id } } })),
  )

useWhenSignedIn(load)
</script>

<template>
  <PageSection v-if="found && (found.length || channels.length)" :title="t('admin.threadTitle')">
    <p class="max-w-prose">{{ t('admin.threadHint') }}</p>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <p v-if="!found.length">{{ t('admin.threadNone') }}</p>
    <ul
      v-else
      :aria-label="t('admin.threadList')"
      class="divide-y divide-default border-y border-default"
    >
      <li v-for="one in found" :key="one.id" class="flex flex-wrap items-center gap-3 py-2">
        <span class="min-w-48 wrap-anywhere">{{ destinationText(one) }}</span>
        <span class="text-muted">{{ t('admin.teamName', { name: one.team }) }}</span>
        <UButton
          v-if="session.administrator"
          color="neutral"
          variant="ghost"
          icon="i-lucide-x"
          :disabled="busy"
          :aria-label="
            t('admin.threadRemove', {
              thread: one.thread,
              channel: one.channel_name || one.channel,
            })
          "
          @click="remove(one.id)"
        />
      </li>
    </ul>
    <form v-if="session.administrator" class="grid max-w-xl gap-4" @submit.prevent="add">
      <UFormField :label="t('admin.threadChannel')">
        <USelect
          v-model="channel"
          :items="channels"
          :aria-label="t('admin.threadChannel')"
          class="w-full"
        />
      </UFormField>
      <UFormField :label="t('admin.threadId')" :help="t('admin.threadIdHint')">
        <UInput v-model="thread" class="w-full font-mono" />
      </UFormField>
      <UFormField :label="t('admin.threadTeam')">
        <USelect v-model="team" :items="teams" :aria-label="t('admin.threadTeam')" class="w-full" />
      </UFormField>
      <div>
        <UButton type="submit" :loading="busy" :disabled="!valid">{{
          t('admin.threadAdd')
        }}</UButton>
      </div>
    </form>
  </PageSection>
  <ErrorNote v-else-if="problem" :text="problemText(problem)" />
</template>
