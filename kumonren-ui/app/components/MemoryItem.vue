<script setup lang="ts">
import type { MemoryRecord } from '~/utils/memory'
import type { Outcome } from '~/utils/outcome'

const props = defineProps<{
  record: MemoryRecord
  /** The teams that the person may share with. */
  teams: string[]
  busy: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()

const api = useHub()
const session = useSessionStore()
const draft = ref<string>()
const removing = ref(false)
const chosen = ref<string>()
const shared = ref('')

const name = computed(() => excerpt(props.record.text))
const corrected = computed(() => props.record.updated_at !== props.record.created_at)

async function save() {
  const { id, team } = props.record
  const body = { text: draft.value ?? '' }
  const saved = await props.change(() =>
    outcome(
      team === null
        ? api.PUT('/api/v1/memories/{id}', { params: { path: { id } }, body })
        : api.PUT('/api/v1/teams/{team}/memories/{id}', { params: { path: { team, id } }, body }),
    ),
  )
  if (saved) draft.value = undefined
}

function remove() {
  const { id, team } = props.record
  return props.change(() =>
    outcome(
      team === null
        ? api.DELETE('/api/v1/memories/{id}', { params: { path: { id } } })
        : api.DELETE('/api/v1/teams/{team}/memories/{id}', { params: { path: { team, id } } }),
    ),
  )
}

async function share() {
  const team = chosen.value
  if (!team) return
  shared.value = ''
  const done = await props.change(() =>
    outcome(
      api.POST('/api/v1/memories/{id}/share', {
        params: { path: { id: props.record.id } },
        body: { team },
      }),
    ),
  )
  if (done) shared.value = `Team ${team} has a copy.`
}
</script>

<template>
  <li class="space-y-2 py-3 text-sm">
    <form v-if="draft !== undefined" class="space-y-2" @submit.prevent="save">
      <UTextarea
        v-model="draft"
        aria-label="Text of the record"
        :maxlength="4000"
        autoresize
        class="w-full"
      />
      <div class="flex gap-2">
        <UButton type="submit" :disabled="busy || !draft.trim()">Save</UButton>
        <UButton color="neutral" variant="ghost" @click="draft = undefined">Cancel</UButton>
      </div>
    </form>
    <p v-else class="max-w-prose whitespace-pre-wrap wrap-anywhere text-highlighted">
      {{ record.text }}
    </p>
    <p class="text-muted">
      {{ originText(record, session.person?.id) }}
      <template v-if="corrected">Corrected on {{ dateTime(record.updated_at) }}.</template>
      <template v-if="record.team">In team {{ record.team }}.</template>
    </p>
    <div v-if="record.may_change" class="flex flex-wrap items-center gap-2">
      <UButton
        :aria-label="`Correct: ${name}`"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="draft = record.text"
      >
        Correct
      </UButton>
      <UButton
        :aria-label="`Delete: ${name}`"
        color="error"
        variant="outline"
        :disabled="busy"
        @click="removing = true"
      >
        Delete
      </UButton>
      <template v-if="record.team === null && teams.length">
        <USelect
          v-model="chosen"
          :items="teams"
          placeholder="Team"
          :aria-label="`Team to share with: ${name}`"
          class="w-40"
        />
        <UButton
          :aria-label="`Share: ${name}`"
          color="neutral"
          variant="outline"
          :disabled="busy || !chosen"
          @click="share"
        >
          Share
        </UButton>
      </template>
    </div>
    <p v-if="shared" role="status">{{ shared }}</p>
    <div v-if="removing" class="flex flex-wrap items-center gap-2">
      <p class="grow">
        {{
          record.team === null
            ? 'It is gone for good. Copies in teams stay.'
            : 'The copy of the team is gone for good. The original stays with its owner.'
        }}
      </p>
      <UButton color="error" :disabled="busy" @click="remove">Delete for good</UButton>
      <UButton color="neutral" variant="ghost" @click="removing = false">Cancel</UButton>
    </div>
  </li>
</template>
