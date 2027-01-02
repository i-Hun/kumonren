<script setup lang="ts">
import { t } from '~/utils/i18n'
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
  if (done) shared.value = team
}
</script>

<template>
  <li class="space-y-2 py-3 text-sm">
    <form v-if="draft !== undefined" class="space-y-2" @submit.prevent="save">
      <UTextarea
        v-model="draft"
        :aria-label="t('library.recordText')"
        :maxlength="4000"
        autoresize
        class="w-full"
      />
      <div class="flex gap-2">
        <UButton type="submit" :disabled="busy || !draft.trim()">{{ t('library.save') }}</UButton>
        <UButton color="neutral" variant="ghost" @click="draft = undefined">{{
          t('library.cancel')
        }}</UButton>
      </div>
    </form>
    <p v-else class="max-w-prose whitespace-pre-wrap wrap-anywhere text-highlighted">
      {{ record.text }}
    </p>
    <p class="text-muted">
      {{ originText(record, session.person?.id) }}
      <template v-if="corrected">{{
        t('library.corrected', { when: dateTime(record.updated_at) })
      }}</template>
      <template v-if="record.team">{{ t('library.inTeam', { team: record.team }) }}</template>
      <template v-if="record.agent">{{
        t('library.forAgent', { agent: agentWords(record.agent) })
      }}</template>
    </p>
    <div v-if="record.may_change" class="flex flex-wrap items-center gap-2">
      <UButton
        :aria-label="t('library.correctRecord', { name })"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="draft = record.text"
      >
        {{ t('library.correct') }}
      </UButton>
      <UButton
        :aria-label="t('library.deleteRecord', { name })"
        color="error"
        variant="outline"
        :disabled="busy"
        @click="removing = true"
      >
        {{ t('library.delete') }}
      </UButton>
      <template v-if="record.team === null && !record.agent && teams.length">
        <USelect
          v-model="chosen"
          :items="teams"
          :placeholder="t('library.team')"
          :aria-label="t('library.teamToShare', { name })"
          class="w-40"
        />
        <UButton
          :aria-label="t('library.shareRecord', { name })"
          color="neutral"
          variant="outline"
          :disabled="busy || !chosen"
          @click="share"
        >
          {{ t('library.share') }}
        </UButton>
      </template>
    </div>
    <p v-if="shared" role="status">{{ t('library.copyShared', { team: shared }) }}</p>
    <div v-if="removing" class="flex flex-wrap items-center gap-2">
      <p class="grow">
        {{ record.team === null ? t('library.deleteOwn') : t('library.deleteCopy') }}
      </p>
      <UButton color="error" :disabled="busy" @click="remove">{{
        t('library.deletePermanently')
      }}</UButton>
      <UButton color="neutral" variant="ghost" @click="removing = false">{{
        t('library.cancel')
      }}</UButton>
    </div>
  </li>
</template>
