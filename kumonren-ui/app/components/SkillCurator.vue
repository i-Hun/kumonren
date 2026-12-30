<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

/** What the curator does with one skill: its stale mark and whether it is left alone. */
const { scope, name, scoped } = defineProps<{ scope: string; name: string; scoped?: boolean }>()

const api = useHub()
const state = shallowRef<{ stale: boolean; excluded: boolean; mayEdit: boolean }>()
const problem = shallowRef<Failure>()
const busy = ref(false)

async function load() {
  const read = await outcome(
    api.GET('/api/v1/skill-curator/skills', { params: { query: { scope } } }),
  )
  if (read.ok) {
    // A skill may be listed once for its age and once for its exclusion.
    const mine = read.data.skills.filter((one) => one.name === name)
    state.value = {
      stale: mine.some((one) => one.stale),
      excluded: mine.some((one) => one.excluded),
      mayEdit: read.data.may_edit,
    }
  } else {
    state.value = undefined
    // Who may not see the curator of this scope is told nothing about it.
    if (read.status !== 403) problem.value = read
  }
}

async function exclude(excluded: boolean) {
  busy.value = true
  problem.value = undefined
  const done = await outcome(
    api.PUT('/api/v1/skill-curator/skills/{name}/excluded', {
      params: { path: { name }, query: { scope } },
      body: { excluded },
    }),
  )
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = undefined
  return load()
})
</script>

<template>
  <div v-if="state || problem" class="space-y-3">
    <UBadge v-if="state?.stale" color="warning">{{ t('curator.staleMark') }}</UBadge>
    <div v-if="state" class="flex flex-wrap items-center gap-3 text-sm">
      <USwitch
        :model-value="state.excluded"
        :disabled="!state.mayEdit || busy"
        :label="t('curator.exclude')"
        @update:model-value="exclude"
      />
      <ULink v-if="!scoped" :to="{ path: '/skill-curator', query: { scope } }">
        {{ t('curator.open') }}
      </ULink>
    </div>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
  </div>
</template>
