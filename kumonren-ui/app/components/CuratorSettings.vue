<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { components } from '~/types/api'

type Settings = components['schemas']['CuratorSettings']

const { scope } = defineProps<{ scope: string }>()

const api = useHub()
const settings = shallowRef<Settings>()
const draft = ref<CuratorDraft>()
const problem = shallowRef<Failure>()
const saved = ref(false)
const busy = ref(false)

const locked = computed(() => !settings.value?.may_edit || busy.value)
const ranges = computed(() => {
  const between = (min: number, max: number) =>
    t('curator.between', { min: numberText(min), max: numberText(max) })
  return {
    limit_bytes: between(4000, 200000),
    target_bytes: t('curator.targetRange', { min: numberText(2000) }),
    every_hours: between(1, 720),
    stale_days: between(1, 3650),
    archive_days: t('curator.archiveRange', { max: numberText(3650) }),
  }
})
const models = computed(() => {
  const own = settings.value?.own.model
  const names = new Set(settings.value?.models)
  if (own) names.add(own)
  return [
    { label: t('curator.inherit'), value: inheritChoice },
    { label: t('curator.installationDefault'), value: defaultChoice },
    ...[...names].map((name) => ({ label: name, value: modelChoice(name) })),
  ]
})
const refusal = computed(() => {
  const failure = problem.value
  if (!failure) return ''
  const { code, field } = failure
  if (code !== 'invalid' || !field) return problemText(failure)
  const known = [...curatorSwitches, ...curatorNumbers, 'model'].includes(field)
  return t('errors.field', { field: known ? t(`curator.${field}`) : field })
})

function take(read: Settings) {
  settings.value = read
  draft.value = curatorDraft(read.own)
}

/** What holds for an unset field is only known when it was unset as saved. */
function inherited(field: keyof Settings['own'], value: string) {
  return settings.value?.own[field] === null
    ? t('curator.inheritedValue', { value })
    : t('curator.inheritedAfterSaving')
}

const onOff = (value: boolean) => (value ? t('curator.on') : t('curator.off'))
const switchedOff = (name: string) => settings.value?.switched_off.includes(name) ?? false

async function load() {
  problem.value = undefined
  const read = await outcome(
    api.GET('/api/v1/skill-curator/settings', { params: { query: { scope } } }),
  )
  if (read.ok) take(read.data)
  else problem.value = read
}

async function save() {
  if (locked.value || !draft.value) return
  busy.value = true
  saved.value = false
  problem.value = undefined
  const done = await outcome(
    api.PUT('/api/v1/skill-curator/settings', {
      params: { query: { scope } },
      body: curatorOwn(draft.value),
    }),
  )
  if (done.ok) {
    take(done.data)
    saved.value = true
  } else problem.value = done
  busy.value = false
}

// A person who is back keeps what they typed.
useWhenSignedIn(() => (settings.value ? undefined : load()))
</script>

<template>
  <PageSection :title="t('curator.settings')">
    <form v-if="settings && draft" class="grid max-w-xl gap-4" novalidate @submit.prevent="save">
      <p v-if="!settings.may_edit" class="text-sm text-muted">{{ t('curator.readOnly') }}</p>
      <div v-for="name in curatorSwitches" :key="name" class="space-y-1">
        <USwitch
          :model-value="!switchedOff(name) && (draft[name] ?? settings.effective[name])"
          :disabled="locked || switchedOff(name)"
          :label="t(`curator.${name}`)"
          @update:model-value="draft[name] = $event"
        />
        <p v-if="switchedOff(name)" class="text-sm text-muted">{{ t('curator.switchedOff') }}</p>
        <p v-else-if="draft[name] === null" class="text-sm text-muted">
          {{ inherited(name, onOff(settings.effective[name])) }}
        </p>
        <UButton
          v-else
          size="xs"
          color="neutral"
          variant="outline"
          :disabled="locked"
          @click="draft[name] = null"
          >{{ t('curator.useInherited') }}</UButton
        >
      </div>
      <UFormField
        v-for="name in curatorNumbers"
        :key="name"
        :label="t(`curator.${name}`)"
        :help="ranges[name]"
        :error="problem?.field === name"
      >
        <!-- A number field answers with a number where it can. -->
        <UInput
          :model-value="draft[name]"
          type="number"
          :name="name"
          :disabled="locked"
          class="w-full sm:w-48"
          @update:model-value="draft[name] = String($event)"
        />
        <p class="mt-1 text-sm text-muted">
          {{
            draft[name] === ''
              ? inherited(name, numberText(settings.effective[name]))
              : t('curator.emptyInherits')
          }}
        </p>
      </UFormField>
      <UFormField :label="t('curator.model')" :error="problem?.field === 'model'">
        <USelect
          v-model="draft.model"
          :items="models"
          :aria-label="t('curator.model')"
          :disabled="locked"
          class="w-full"
        />
        <p v-if="draft.model === inheritChoice" class="mt-1 text-sm text-muted">
          {{ inherited('model', settings.effective.model || t('curator.installationDefault')) }}
        </p>
      </UFormField>
      <div class="flex items-center gap-3">
        <UButton type="submit" :loading="busy" :disabled="!settings.may_edit">{{
          t('curator.save')
        }}</UButton>
        <span v-if="saved" role="status" class="text-sm">{{ t('curator.saved') }}</span>
      </div>
    </form>
    <ErrorNote
      v-if="problem"
      :text="refusal"
      :actions="settings ? undefined : [{ label: t('chat.readAgain'), onClick: load }]"
    />
  </PageSection>
</template>
