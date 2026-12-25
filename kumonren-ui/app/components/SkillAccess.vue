<script setup lang="ts">
import type { components } from '~/types/api'

type Change = components['schemas']['SkillAccessChange']

const props = defineProps<{ scope: string; name: string; mayPublish: boolean }>()

const api = useHub()
const changes = ref<Change[]>([])
const loaded = ref(false)
const other = ref('')
const problem = ref('')
const busy = ref(false)

/** The last change for each scope decides. */
const last = computed(() => {
  const found = new Map<string, Change>()
  for (const change of changes.value) {
    const before = found.get(change.with)
    if (!before || before.number < change.number) found.set(change.with, change)
  }
  return found
})
const shared = computed(() => [...last.value.values()].filter((change) => change.given))

async function load() {
  const read = await outcome(
    api.GET('/api/v1/skills/{name}/access', {
      params: { path: { name: props.name }, query: { scope: props.scope } },
    }),
  )
  if (read.ok) {
    changes.value = read.data.changes
    loaded.value = true
  } else problem.value = problemText(read)
}

async function give(scope: string, given: boolean) {
  busy.value = true
  problem.value = ''
  const done = await outcome(
    api.PUT('/api/v1/skills/{name}/access', {
      params: { path: { name: props.name }, query: { scope: props.scope } },
      body: { with: scope, given, seen: last.value.get(scope)?.number ?? 0 },
    }),
  )
  if (done.ok) other.value = ''
  else problem.value = problemText(done)
  await load()
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = ''
  return load()
})
</script>

<template>
  <PageSection title="Who else may use it">
    <p v-if="loaded && !shared.length">Nobody else.</p>
    <ul v-else class="divide-y divide-default border-y border-default text-sm">
      <li v-for="change in shared" :key="change.with" class="flex items-center gap-2 py-2">
        <span class="mr-auto font-mono text-xs">{{ change.with }}</span>
        <UButton
          v-if="mayPublish"
          size="xs"
          color="neutral"
          variant="outline"
          :loading="busy"
          @click="give(change.with, false)"
        >
          Take back
        </UButton>
      </li>
    </ul>
    <form v-if="mayPublish" class="flex gap-2" @submit.prevent="give(other.trim(), true)">
      <UInput v-model="other" aria-label="Scope to share with" placeholder="team/name" />
      <UButton
        type="submit"
        color="neutral"
        variant="outline"
        :loading="busy"
        :disabled="!other.trim()"
        >Share</UButton
      >
    </form>
    <ErrorNote v-if="problem" :text="problem" />
  </PageSection>
</template>
