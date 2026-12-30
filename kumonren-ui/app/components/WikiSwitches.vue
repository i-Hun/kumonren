<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { WikiSettings } from '~/composables/useWiki'
import type { paths } from '~/types/api'

type Change = paths['/api/v1/wiki/settings']['put']['requestBody']['content']['application/json']

const api = useHub()
const { settings, load } = useWiki()
const problem = shallowRef<() => string>()
const busy = ref(false)
const collection = shallowRef<WikiSettings['collection']>()
let reading = 0

async function refresh() {
  const now = ++reading
  collection.value = undefined
  problem.value = undefined
  const answer = await load()
  if (now !== reading) return
  if (answer.ok) collection.value = answer.data.collection
  else problem.value = () => t('library.settingsFailed', { reason: problemText(answer) })
}

useWhenSignedIn(refresh)

const switches = computed(() => {
  const read = settings.value
  if (!read) return []
  const all: { label: string; on: boolean; may: boolean; change: Omit<Change, 'enabled'> }[] = [
    {
      label: t('library.installationWiki'),
      on: read.installation.enabled,
      may: read.installation.may_change,
      change: { of: 'installation' },
    },
  ]
  if (!read.installation.enabled) return all.filter((one) => one.may)
  all.push({
    label: t('library.personalWiki'),
    on: read.personal.enabled,
    may: true,
    change: { of: 'personal' },
  })
  for (const team of read.teams) {
    all.push({
      label: t('library.teamWiki', { name: team.team }),
      on: team.enabled,
      may: team.may_change,
      change: { of: 'team', team: team.team },
    })
  }
  return all.filter((one) => one.may)
})

async function set(change: Omit<Change, 'enabled'>, enabled: boolean) {
  if (busy.value) return
  busy.value = true
  problem.value = undefined
  const done = await outcome(api.PUT('/api/v1/wiki/settings', { body: { ...change, enabled } }))
  await refresh()
  busy.value = false
  if (!done.ok) problem.value = () => problemText(done)
}
</script>

<template>
  <PageSection v-if="switches.length" id="wiki-switches" :title="t('library.switches')">
    <USwitch
      v-for="one in switches"
      :key="one.label"
      :label="one.label"
      :model-value="one.on"
      :disabled="busy"
      @update:model-value="set(one.change, $event)"
    />
    <div
      v-if="settings?.installation.enabled && collection"
      class="space-y-2 border-t border-default pt-3"
    >
      <h3 class="font-semibold text-highlighted">{{ t('library.autoUpdates') }}</h3>
      <p class="max-w-prose text-sm">
        {{ t('library.updateHelp') }}
      </p>
      <div class="flex flex-wrap items-center gap-x-4 gap-y-2">
        <div role="status" class="text-sm">
          <p v-if="collection.paused">{{ t('library.paused') }}</p>
          <p v-else-if="!settings.personal.enabled">
            {{ t('library.updatesOff') }}
          </p>
          <p v-if="collection.last_at" class="text-muted">
            {{ t('library.lastRun', { when: dateTime(collection.last_at) }) }} ·
            {{ t('library.changes', { n: numberText(collection.changes) }, collection.changes) }} ·
            {{ t('library.tokens', { n: numberText(collection.tokens) }, collection.tokens) }}
          </p>
          <p v-else class="text-muted">{{ t('library.noRuns') }}</p>
          <ul
            v-if="settings.personal.enabled && collection.pages.length"
            :aria-label="t('library.changedPages')"
            class="mt-1 flex flex-wrap gap-x-4 gap-y-1"
          >
            <li v-for="page in collection.pages" :key="page.id">
              <NuxtLink
                :to="`/wiki/${encodeURIComponent(page.id)}`"
                class="wrap-anywhere text-primary underline"
              >
                {{ page.title }}
              </NuxtLink>
            </li>
          </ul>
        </div>
        <UButton
          color="neutral"
          variant="outline"
          :icon="collection.paused ? 'i-lucide-play' : 'i-lucide-pause'"
          :disabled="busy"
          @click="set({ of: 'collection' }, collection.paused)"
        >
          {{ collection.paused ? t('library.resumeUpdates') : t('library.pauseUpdates') }}
        </UButton>
      </div>
    </div>
  </PageSection>
  <ErrorNote v-if="problem" :text="problem()" />
</template>
