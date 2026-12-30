<script setup lang="ts">
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import { teamMarkIcon } from '~/utils/teamSpace'

type Profile = components['schemas']['TeamProfile']
type Mark = components['schemas']['TeamMark']

const props = defineProps<{ profile: Profile }>()
const emit = defineEmits<{ saved: [profile: Profile] }>()
const api = useHub()
const { refresh } = useTeamProfiles()
const name = ref(props.profile.name)
const mark = ref<Mark>(props.profile.mark)
const marks: Mark[] = ['users', 'compass', 'flask-conical', 'layers', 'rocket', 'shield']
const choices = computed(() =>
  marks.map((value) => ({
    value,
    label: t(`shell.teamMarks.${value}`),
    icon: teamMarkIcon(value),
  })),
)
const busy = ref(false)
const saved = ref(false)
const problem = shallowRef<() => string>()

async function save() {
  if (busy.value || !name.value.trim()) return
  busy.value = true
  saved.value = false
  problem.value = undefined
  const done = await outcome(
    api.PUT('/api/v1/teams/{team}/profile', {
      params: { path: { team: props.profile.slug } },
      body: { name: name.value.trim(), mark: mark.value },
    }),
  )
  if (done.ok) {
    name.value = done.data.name
    mark.value = done.data.mark
    emit('saved', done.data)
    saved.value = true
    void refresh()
  } else problem.value = () => problemText(done)
  busy.value = false
}
</script>

<template>
  <PageSection :title="t('shell.teamIdentity')">
    <form class="flex flex-wrap items-end gap-3" @submit.prevent="save">
      <UFormField :label="t('shell.teamName')" class="min-w-0 flex-auto sm:max-w-xs">
        <UInput
          v-model="name"
          :aria-label="t('shell.teamName')"
          :disabled="busy"
          required
          maxlength="80"
          class="w-full"
        />
      </UFormField>
      <UFormField :label="t('shell.teamMark')">
        <USelectMenu
          v-model="mark"
          :items="choices"
          :aria-label="t('shell.teamMark')"
          :disabled="busy"
          :icon="teamMarkIcon(mark)"
          :search-input="false"
          value-key="value"
          class="w-36"
        />
      </UFormField>
      <UButton type="submit" :loading="busy" :disabled="!name.trim()">{{
        t('library.save')
      }}</UButton>
    </form>
    <p v-if="saved" role="status" class="text-sm text-muted">{{ t('shell.teamSaved') }}</p>
    <ErrorNote v-if="problem" :text="problem()" />
  </PageSection>
</template>
