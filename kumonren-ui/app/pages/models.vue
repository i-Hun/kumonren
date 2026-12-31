<script setup lang="ts">
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import {
  readModelPurposes,
  setPurposeBackups,
  setPurposeModel,
  type ModelPurposes,
} from '~/utils/modelPurposes'
import { costText, dollars } from '~/utils/money'

const labels = computed(() => ({
  chat: t('modelPurposes.chat'),
  card: t('modelPurposes.card'),
  subagent: t('modelPurposes.subagent'),
  specialist: t('modelPurposes.specialist'),
  review: t('modelPurposes.review'),
  judge: t('modelPurposes.judge'),
  scheduled: t('modelPurposes.scheduled'),
  compaction: t('modelPurposes.compaction'),
  extraction: t('modelPurposes.extraction'),
  advisor: t('modelPurposes.advisor'),
}))
const sources = computed(() => ({
  chat: t('modelPurposes.fromChat'),
  card: t('modelPurposes.fromCard'),
  subagent: t('modelPurposes.fromSubagents'),
  specialist: t('modelPurposes.fromSpecialists'),
  review: t('modelPurposes.fromReviews'),
  judge: t('modelPurposes.fromJudge'),
  scheduled: t('modelPurposes.fromScheduled'),
  compaction: t('modelPurposes.fromSummaries'),
  extraction: t('modelPurposes.fromExtraction'),
  advisor: t('modelPurposes.fromAdvisor'),
  lead: t('modelPurposes.fromLead'),
  session: t('modelPurposes.fromConversation'),
  operator: t('modelPurposes.fromOperator'),
  explicit: t('modelPurposes.explicit'),
  setting: t('modelPurposes.boardSetting'),
  none: t('cardModels.none'),
}))

function source(row: components['schemas']['ModelPurposeSetting']) {
  if (row.purpose === 'advisor' && row.source === 'none') return t('modelPurposes.advisorOff')
  if (row.source !== row.purpose) return sources.value[row.source]
  return row.purpose === 'card' ? sources.value.setting : t('modelPurposes.setHere')
}

function cost({ cost_micro, held_micro }: components['schemas']['ModelOperation']) {
  if (cost_micro !== null) return costText({ settled_micro: cost_micro, held_micro })
  return held_micro
    ? t('modelPurposes.unknownHeld', { held: dollars(held_micro) })
    : t('modelPurposes.unknownCost')
}

const api = useHub()
const chat = useChatStore()
const { setup } = useSetup()
const agents = useAgents()
// As on the start page, a space cannot be a team name.
const personal = ' '
const scope = ref(String(useRoute().query.team ?? '') || personal)
const team = computed(() => (scope.value === personal ? null : scope.value))
const scopes = computed(() => [
  { label: t('modelPurposes.personal'), value: personal },
  ...(agents.value?.teams ?? []).map((team) => ({ label: t('chat.team', { team }), value: team })),
])
const board = computed(() =>
  team.value === null ? '/board' : `/teams/${encodeURIComponent(team.value)}/board`,
)
const settings = shallowRef<ModelPurposes>()
const problem = shallowRef<Failure>()
const failure = shallowRef<Failure>()
const editing = ref<components['schemas']['ModelPurpose']>()
const draft = ref<string | null>(null)
const chain = ref<string[]>([])
const busy = ref(false)
const keys = retryKeys()
let reading = 0

function edit(row?: components['schemas']['ModelPurposeSetting']) {
  editing.value = row?.purpose
  draft.value = row?.model ?? null
  chain.value = [...(row?.backups ?? [])]
  failure.value = undefined
}

async function refresh() {
  const mine = ++reading
  problem.value = undefined
  const read = await readModelPurposes(api, team.value)
  if (mine !== reading) return
  settings.value = read.ok ? read.data : undefined
  if (!read.ok) problem.value = read
  if (!settings.value?.can_edit) edit()
}

function load() {
  edit()
  settings.value = undefined
  return refresh()
}

function reordered(row: components['schemas']['ModelPurposeSetting']) {
  return chain.value.join('\n') !== row.backups.join('\n')
}

function valid(row: components['schemas']['ModelPurposeSetting']) {
  const offered = (name: string) => settings.value?.models.includes(name)
  const model = draft.value === row.model || draft.value === null || offered(draft.value)
  const changed = draft.value !== row.model || reordered(row)
  return model && changed && (!reordered(row) || chain.value.every(offered))
}

async function send(row: components['schemas']['ModelPurposeSetting']) {
  const card = row.purpose === 'card'
  const request = {
    team: team.value,
    purpose: row.purpose,
    model: draft.value,
    backups: reordered(row) ? [...chain.value] : undefined,
  }
  const key = keys.of(request)
  let done: Awaited<ReturnType<typeof setPurposeModel>> | undefined
  if (!request.backups || (card && draft.value !== row.model))
    done = await setPurposeModel(api, request.team, request.purpose, request.model, key)
  if (request.backups && (!done || done.ok))
    done = await setPurposeBackups(
      api,
      request.team,
      request.purpose,
      card ? null : request.model,
      request.backups,
      key,
    )
  keys.answered(request, done!.ok ? 200 : done!.status)
  return done!
}

async function save(row: components['schemas']['ModelPurposeSetting']) {
  if (busy.value || !settings.value?.can_edit || !valid(row)) return
  const mine = reading
  busy.value = true
  const done = await send(row)
  if (mine === reading) {
    if (done.ok) edit()
    else failure.value = done
    await refresh()
  }
  busy.value = false
}

watch(scope, load)
useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('modelPurposes.title')">
    <section class="space-y-3">
      <p class="max-w-prose">
        {{ t('modelPurposes.intro') }}
      </p>
      <ULink v-if="setup" to="/setup" class="inline-block underline">{{ t('setup.title') }}</ULink>
      <USelect
        v-model="scope"
        :items="scopes"
        :aria-label="t('modelPurposes.scope')"
        :disabled="busy"
        class="w-full sm:w-64"
      />
      <ErrorNote
        v-if="chat.agentsProblem"
        :text="chat.agentsProblem"
        :actions="[{ label: t('modelPurposes.readTeams'), onClick: chat.loadAgents }]"
      />
      <ErrorNote
        v-if="problem"
        :text="problemText(problem)"
        :actions="[{ label: t('chat.readAgain'), onClick: load }]"
      />
      <p v-else-if="!settings" role="status" class="text-muted">{{ t('chat.loading') }}</p>
      <p v-else-if="!settings.can_edit" class="text-sm text-muted">
        {{ t('modelPurposes.leadOnly') }}
      </p>
    </section>

    <template v-if="settings">
      <PageSection :title="t('modelPurposes.byPurpose')">
        <ul class="divide-y divide-default border-y border-default">
          <li
            v-for="row in settings.purposes"
            :key="row.purpose"
            class="space-y-1 py-2.5 wrap-anywhere"
          >
            <div class="flex items-center justify-between gap-3">
              <div class="min-w-0">
                <h3 class="font-semibold text-highlighted">{{ labels[row.purpose] }}</h3>
                <p>
                  <template v-if="row.effective_model || row.model"
                    >{{ row.effective_model ?? row.model }} ·
                  </template>
                  <span class="text-sm text-muted">{{ source(row) }}</span>
                </p>
              </div>
              <UButton
                v-if="settings.can_edit"
                color="neutral"
                variant="outline"
                size="sm"
                :aria-label="t('modelPurposes.changePurpose', { purpose: labels[row.purpose] })"
                :aria-expanded="editing === row.purpose"
                :disabled="busy"
                @click="edit(editing === row.purpose ? undefined : row)"
                >{{ t('modelPurposes.change') }}</UButton
              >
            </div>
            <ErrorNote
              v-if="
                editing !== row.purpose &&
                row.effective_model &&
                !settings.models.includes(row.effective_model)
              "
              quiet
              :text="modelUnavailable()"
            />
            <p v-if="row.backups.length" class="text-sm text-muted">
              {{ t('modelPurposes.backupList', { models: row.backups.join(' → ') }) }}
            </p>
            <p
              v-if="row.purpose === 'chat' && !row.model && !row.effective_model"
              class="text-sm text-muted"
            >
              {{ t('modelPurposes.firstMessage') }}
            </p>
            <p v-if="row.purpose === 'card'" class="max-w-prose text-sm text-muted">
              {{ t('modelPurposes.cardPriority') }}
              <ULink :to="board">{{ t('modelPurposes.chooseOnCard') }}</ULink>
            </p>
            <p v-if="row.purpose === 'extraction'" class="max-w-prose text-sm text-muted">
              {{ t('modelPurposes.extractionNote') }}
            </p>
            <p v-if="row.purpose === 'advisor'" class="max-w-prose text-sm text-muted">
              {{ t('modelPurposes.advisorNote') }}
            </p>
            <form v-if="editing === row.purpose" class="space-y-3 py-2" @submit.prevent="save(row)">
              <CardModelSelect
                v-model="draft"
                :label="labels[row.purpose]"
                :models="settings.models"
                :inherit="
                  t(
                    row.purpose === 'advisor'
                      ? 'modelPurposes.advisorOff'
                      : 'modelPurposes.noSetting',
                  )
                "
                :disabled="busy"
              />
              <ModelBackups
                v-if="row.chainable"
                v-model="chain"
                :models="settings.models"
                :primary="draft ?? row.effective_model"
                :disabled="busy"
              />
              <ErrorNote
                v-if="failure"
                :text="
                  failure.code === 'not_allowed'
                    ? t('modelPurposes.leadOnly')
                    : problemText(failure)
                "
              />
              <div class="flex gap-2">
                <UButton type="submit" :loading="busy" :disabled="!valid(row)">{{
                  t('cardModels.saveSetting')
                }}</UButton>
                <UButton color="neutral" variant="outline" :disabled="busy" @click="edit()">{{
                  t('chat.cancel')
                }}</UButton>
              </div>
            </form>
          </li>
        </ul>
      </PageSection>

      <PageSection v-if="settings.can_edit" :title="t('modelPurposes.recent')">
        <p v-if="!settings.operations.length" class="text-muted">
          {{ t('modelPurposes.noRequests') }}
        </p>
        <ol
          v-else
          :aria-label="t('modelPurposes.requests')"
          class="divide-y divide-default border-y border-default"
        >
          <li
            v-for="entry in settings.operations"
            :key="entry.request_id"
            class="space-y-1 py-2.5 text-sm wrap-anywhere"
          >
            <div class="flex flex-wrap justify-between gap-x-3">
              <h3 class="font-semibold text-highlighted">
                {{ entry.purpose === 'chat' ? t('chat.conversation') : labels[entry.purpose] }}
              </h3>
              <span class="tabular-nums">{{ cost(entry) }}</span>
            </div>
            <p>
              {{
                t('modelPurposes.actual', {
                  model: entry.actual_model ?? t('modelPurposes.notRecorded'),
                })
              }}
            </p>
            <p class="text-muted">
              {{
                t('modelPurposes.selected', { model: entry.model, source: sources[entry.source] })
              }}
            </p>
            <ModelSkips :skipped="entry.skipped" />
            <p class="font-mono text-xs text-muted">{{ entry.request_id }}</p>
          </li>
        </ol>
      </PageSection>
    </template>
  </ScrollPage>
</template>
