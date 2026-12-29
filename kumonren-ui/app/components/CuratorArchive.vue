<script setup lang="ts">
import { t } from '~/utils/i18n'
import { dateTime } from '~/utils/dateTime'
import type { Failure } from '~/utils/outcome'

const { scope, mayEdit, revision } = defineProps<{
  scope: string
  mayEdit: boolean
  /** Changes when the archive has to be read again. */
  revision: number
}>()

const api = useHub()
const skills = shallowRef<{ name: string; archived_at: string }[]>()
const problem = shallowRef<Failure>()
const failure = shallowRef<Failure>()
const busy = ref(false)

async function load() {
  const read = await outcome(
    api.GET('/api/v1/skill-curator/archive', { params: { query: { scope } } }),
  )
  problem.value = read.ok ? undefined : read
  if (read.ok) skills.value = read.data.skills
}

async function restore(name: string) {
  busy.value = true
  failure.value = undefined
  const done = await outcome(
    api.POST('/api/v1/skill-curator/archive/{name}/restore', {
      params: { path: { name }, query: { scope } },
    }),
  )
  if (!done.ok) failure.value = done
  await load()
  busy.value = false
}

watch(() => revision, load)
useWhenSignedIn(load)
</script>

<template>
  <PageSection :title="t('curator.archive')">
    <ErrorNote v-if="failure" :text="problemText(failure)" />
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <p v-if="skills && !skills.length">{{ t('curator.noArchive') }}</p>
    <ul v-else-if="skills" class="divide-y divide-default border-y border-default text-sm">
      <li v-for="skill in skills" :key="skill.name" class="flex flex-wrap items-center gap-2 py-2">
        <span class="font-semibold wrap-anywhere">{{ skill.name }}</span>
        <span class="mr-auto text-muted">{{
          t('curator.archivedAt', { time: dateTime(skill.archived_at) })
        }}</span>
        <UButton
          size="xs"
          color="neutral"
          variant="outline"
          :disabled="!mayEdit || busy"
          @click="restore(skill.name)"
          >{{ t('curator.restore') }}</UButton
        >
      </li>
    </ul>
  </PageSection>
</template>
