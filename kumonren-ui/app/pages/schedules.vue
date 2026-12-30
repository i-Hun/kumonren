<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure, Outcome } from '~/utils/outcome'
import type { Trigger } from '~/utils/triggers'

const { team = undefined } = defineProps<{ team?: string }>()
const api = useHub()
const triggers = ref<Trigger[]>()
const away = ref(true)
const problem = shallowRef<Failure>()
const busy = ref(false)

/** Where a program sends its events. The secret is nowhere else, so it stays until the page is left. */
const made = ref<{ name: string; address: string; secret: string }>()

async function load() {
  const read = await outcome(
    api.GET('/api/v1/triggers', { params: { query: team ? { team } : undefined } }),
  )
  if (read.ok) {
    triggers.value = read.data.triggers
    away.value = read.data.works_while_away
  } else problem.value = read
}

/** One change at a time, and whether it was made. The list is read again either way. */
async function change(send: () => Promise<Outcome<unknown>>): Promise<boolean> {
  busy.value = true
  problem.value = undefined
  const done = await send()
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
  return done.ok
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('admin.schedules')">
    <section class="space-y-3">
      <p class="max-w-prose">
        {{ t('admin.scheduleHint') }}
      </p>
      <p v-if="!away" role="status">
        {{ t('admin.scheduleAway') }}
        <ULink to="/background" external>{{ t('admin.change') }}</ULink>
      </p>
      <ErrorNote v-if="problem" :text="problemText(problem)" />
    </section>

    <PageSection v-if="made" :aria-label="t('admin.eventTarget')" :title="made.name">
      <p>{{ t('admin.copyEvent') }}</p>
      <CopiedValue :label="t('admin.eventAddress')" :value="made.address" />
      <CopiedValue :label="t('admin.eventSecret')" :value="made.secret" />
    </PageSection>

    <PageSection :title="t('admin.yours')">
      <p v-if="triggers && !triggers.length">{{ t('admin.noTriggers') }}</p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <TriggerItem
          v-for="entry in triggers"
          :key="entry.id"
          :entry="entry"
          :team="team"
          :busy="busy"
          :change="change"
        />
      </ul>
    </PageSection>

    <TriggerCreate :team="team" :busy="busy" :change="change" @events="made = $event" />
  </ScrollPage>
</template>
