<script setup lang="ts">
import LimitSelect from '~/components/LimitSelect.vue'
import type { paths } from '~/types/api'
import { limitName, type Limit } from '~/utils/autonomy'
import { t } from '~/utils/i18n'

const { team } = defineProps<{ team: string }>()
const api = useHub()
const session = useSessionStore()
const path = '/api/v1/teams/{team}/autonomy'
const limits =
  shallowRef<paths[typeof path]['get']['responses'][200]['content']['application/json']>()
const problem = shallowRef<() => string>()

async function load() {
  const person = session.person?.id
  const answer = await outcome(api.GET(path, { params: { path: { team } } }))
  if (person !== session.person?.id) return
  limits.value = answer.ok ? answer.data : undefined
  problem.value = answer.ok ? undefined : () => problemText(answer)
}

const save = (level: Limit | null) =>
  outcome(api.PUT(path, { params: { path: { team } }, body: { level } }))

const saving = shallowRef(false)

async function choose(ask: boolean) {
  saving.value = true
  const answer = await outcome(
    api.PUT('/api/v1/teams/{team}/autonomy/critical', {
      params: { path: { team } },
      body: { ask },
    }),
  )
  if (answer.ok) await load()
  else problem.value = () => problemText(answer)
  saving.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <PageSection :title="t('autonomy.limitTitle')">
    <ErrorNote
      v-if="problem"
      :text="problem()"
      :actions="[{ label: t('shell.retry'), onClick: load }]"
    />
    <div v-if="limits" class="space-y-2 text-sm">
      <LimitSelect
        :limit="limits.team"
        :label="t('autonomy.limitTitle')"
        :disabled="!limits.may_edit"
        :save="save"
        @answered="load"
      />
      <p v-if="limits.installation !== 'full'" class="text-muted">
        {{ t('autonomy.limitCompany', { limit: limitName(limits.installation) }) }}
      </p>
      <p v-if="limits.effective !== (limits.team ?? 'full')" class="text-muted">
        {{ t('autonomy.limitHolds', { limit: limitName(limits.effective) }) }}
      </p>
      <p class="max-w-prose text-muted">{{ t('autonomy.limitTeamHelp') }}</p>
      <USwitch
        :model-value="limits.asks_critical"
        :label="t('autonomy.teamAsks')"
        :description="t('autonomy.teamAsksHelp')"
        :disabled="!limits.may_edit || saving"
        @update:model-value="choose"
      />
    </div>
  </PageSection>
</template>
