<script setup lang="ts">
/** The channels or groups that an administrator shares with the bot. */
import { t } from '~/utils/i18n'
import type { Failure, Outcome } from '~/utils/outcome'

const api = useHub()
const session = useSessionStore()
const chat = useChatStore()
const telegram = computed(() => chat.agents?.chat === 'Telegram')
const slack = computed(() => chat.agents?.chat === 'Slack')
const found = ref<{
  enabled: boolean
  channels: {
    id: string
    name: string
    chat: string
    private: boolean
    allowed: boolean
    team: string | null
    files: boolean
    approval: boolean
  }[]
}>()
const several = computed(() => new Set(found.value?.channels.map(({ chat }) => chat)).size > 1)
const teams = ref<string[]>([])
const problem = shallowRef<Failure>()
const busy = ref(false)
const fixed = computed(() => busy.value || !session.administrator)

/** A select has no empty value, so this stands for no team. No team has this name. */
const noTeam = '-'
const choices = computed(() => [
  { label: t('admin.sharedNoTeam'), value: noTeam },
  ...teams.value.map((team) => ({ label: team, value: team })),
])

async function load() {
  if (!session.reviews) return
  const read = await outcome(api.GET('/api/v1/shared-chats'))
  if (!read.ok) {
    // A hub whose chat does not support sharing has nothing to show.
    if (read.status !== 404) problem.value ??= read
    return
  }
  found.value = read.data
  const known = await outcome(api.GET('/api/v1/teams'))
  if (known.ok) teams.value = known.data.teams
  else problem.value = known
}

/** One change at a time. What is shown is read again either way. */
async function change(send: () => Promise<Outcome<unknown>>) {
  busy.value = true
  problem.value = undefined
  const done = await send()
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
}

const enable = (enabled: boolean) =>
  change(() => outcome(api.PUT('/api/v1/shared-chats', { body: { enabled } })))

const put = (
  channel: string,
  allowed: boolean,
  team: string | null,
  settings?: { files?: boolean; approval?: boolean },
) =>
  change(() =>
    outcome(
      api.PUT('/api/v1/shared-chats/channels/{channel}', {
        params: { path: { channel } },
        body: { allowed, team, ...settings },
      }),
    ),
  )

useWhenSignedIn(load)
</script>

<template>
  <PageSection
    v-if="found"
    :title="
      telegram
        ? t('admin.sharedTelegramTitle')
        : slack
          ? t('admin.sharedSlackTitle')
          : t('admin.sharedTitle')
    "
  >
    <p class="max-w-prose">
      {{ telegram ? t('admin.sharedTelegramHint') : t('admin.sharedHint') }}
    </p>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <UCheckbox
      :model-value="found.enabled"
      :disabled="fixed"
      :label="telegram ? t('admin.sharedTelegramEnable') : t('admin.sharedEnable')"
      @update:model-value="enable($event === true)"
    />
    <p v-if="!found.channels.length">
      {{
        telegram
          ? t('admin.sharedTelegramNone')
          : slack
            ? t('admin.sharedSlackNone')
            : t('admin.sharedNone')
      }}
    </p>
    <ul
      v-else
      :aria-label="telegram ? t('admin.sharedTelegramGroups') : t('admin.sharedChannels')"
      class="divide-y divide-default border-y border-default"
    >
      <li
        v-for="channel in found.channels"
        :key="channel.id"
        class="flex flex-wrap items-center gap-3 py-2"
      >
        <UCheckbox
          class="min-w-48 wrap-anywhere"
          :model-value="channel.allowed"
          :disabled="fixed"
          :label="several ? `${channel.name} (${channel.chat})` : channel.name"
          :description="
            channel.private
              ? telegram
                ? t('admin.sharedTelegramPrivate')
                : t('admin.sharedPrivate')
              : undefined
          "
          @update:model-value="put(channel.id, $event === true, channel.team)"
        />
        <USelect
          v-if="channel.allowed"
          :model-value="channel.team ?? noTeam"
          :items="choices"
          :disabled="fixed"
          :aria-label="
            telegram
              ? t('admin.sharedTelegramTeam', { group: channel.name })
              : t('admin.sharedTeam', { channel: channel.name })
          "
          class="min-w-40"
          @update:model-value="put(channel.id, true, $event === noTeam ? null : String($event))"
        />
        <UCheckbox
          v-if="channel.allowed"
          :model-value="channel.files"
          :disabled="fixed"
          :label="t('admin.sharedFiles')"
          @update:model-value="put(channel.id, true, channel.team, { files: $event === true })"
        />
        <UCheckbox
          v-if="channel.allowed"
          :model-value="channel.approval"
          :disabled="fixed"
          :label="t('admin.sharedApproval')"
          @update:model-value="put(channel.id, true, channel.team, { approval: $event === true })"
        />
      </li>
    </ul>
  </PageSection>
  <ErrorNote v-else-if="problem" :text="problemText(problem)" />
</template>
