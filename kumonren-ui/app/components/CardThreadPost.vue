<script setup lang="ts">
/** A member posts the result of a card of their team to a thread of the team. */
import { t } from '~/utils/i18n'
import type { ChatFile } from '~/types/chat'
import type { Failure } from '~/utils/outcome'
import { destinationText, type ThreadDestination } from '~/utils/threadDestinations'

const props = defineProps<{
  team: string
  task: string
  /** The last read of the card. An agent may attach while the page is open. */
  read?: unknown
}>()

const api = useHub()
const destinations = shallowRef<ThreadDestination[]>([])
const files = shallowRef<ChatFile[]>([])
const destination = ref<string>()
/** Nothing is chosen for the person. */
const chosen = ref<string[]>([])
const problem = shallowRef<Failure>()
const posted = ref(false)
const busy = ref(false)

const choices = computed(() =>
  destinations.value.map((one) => ({ label: destinationText(one), value: one.id })),
)

async function load() {
  const known = await outcome(
    api.GET('/api/v1/thread-destinations', { params: { query: { team: props.team } } }),
  )
  if (!known.ok) return
  destinations.value = known.data.destinations
  if (!destinations.value.length) return
  const read = await outcome(
    api.GET('/api/v1/teams/{team}/board/{task}/files', {
      params: { path: { team: props.team, task: props.task } },
    }),
  )
  if (!read.ok) return
  files.value = read.data.files
  chosen.value = chosen.value.filter((id) => files.value.some((file) => file.id === id))
}

function choose(id: string, on: boolean) {
  posted.value = false
  chosen.value = on ? [...chosen.value, id] : chosen.value.filter((one) => one !== id)
}

async function post() {
  if (!destination.value || busy.value) return
  busy.value = true
  posted.value = false
  problem.value = undefined
  const done = await outcome(
    api.POST('/api/v1/teams/{team}/board/{task}/thread', {
      params: { path: { team: props.team, task: props.task } },
      body: { destination: destination.value, files: chosen.value },
    }),
  )
  if (done.ok) posted.value = true
  else problem.value = done
  busy.value = false
}

watch(() => props.read, load)
useWhenSignedIn(load)
</script>

<template>
  <PageSection v-if="destinations.length" :title="t('admin.cardPost')">
    <form class="grid max-w-xl gap-4" @submit.prevent="post">
      <UFormField :label="t('admin.cardThread')">
        <USelect
          v-model="destination"
          :items="choices"
          :aria-label="t('admin.cardThread')"
          class="w-full"
        />
      </UFormField>
      <fieldset v-if="files.length" class="grid gap-2">
        <legend class="mb-2 text-sm font-medium">{{ t('admin.cardFiles') }}</legend>
        <UCheckbox
          v-for="file in files"
          :key="file.id"
          class="wrap-anywhere"
          :model-value="chosen.includes(file.id)"
          :label="file.name"
          @update:model-value="choose(file.id, $event === true)"
        />
      </fieldset>
      <div>
        <UButton type="submit" :loading="busy" :disabled="!destination">{{
          t('admin.cardPost')
        }}</UButton>
      </div>
      <p v-if="posted" role="status">{{ t('admin.cardPosted') }}</p>
      <ErrorNote v-if="problem" :text="problemText(problem)" />
    </form>
  </PageSection>
</template>
