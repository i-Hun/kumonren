<script setup lang="ts">
import DelegationDepthSetting from '~/components/DelegationDepthSetting.vue'
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import {
  modes as levels,
  type Aspect,
  type AspectValue,
  type AutonomySettings,
} from '~/utils/autonomy'
import { useSessionStore } from '~/stores/session'

const api = useHub()
const session = useSessionStore()
const agents = useAgents()
const read = shallowRef<AutonomySettings>()
const problem = shallowRef<Failure>()
const open = ref(false)
/** Cards that wait and could go to the agent, while this is offered. */
const offered = ref(0)
/** How many went, once the person handed them over. */
const handed = ref<number>()
const handing = ref(false)
const tool = ref('')
/** Whose settings are shown: another person who signs in gets their own. */
let owner: string | undefined

const modes = computed(() =>
  levels.map((value) => {
    const changes = value === read.value?.mode ? read.value.changes : 0
    return {
      value,
      label: modeName(value),
      help: t(`autonomy.${value}Help`),
      risk: value === 'yolo' ? t('autonomy.yoloRisk') : undefined,
      note: changes ? t('autonomy.changesBelow', { n: numberText(changes) }, changes) : undefined,
    }
  }),
)
const groups = computed(() =>
  (['cards', 'outside', 'conversations', 'learning'] as const).map((id) => ({
    id,
    aspects: read.value?.aspects.filter((aspect) => aspect.group === id) ?? [],
  })),
)
const refusal = computed(() => {
  if (!problem.value) return
  if (problem.value.code === 'invalid_tool') return t('autonomy.invalidTool')
  return problemText(problem.value)
})

// One request at a time: a reading never shows what a later change has undone.
let last: Promise<unknown> = Promise.resolve()
function inTurn<T>(run: () => Promise<T>): Promise<T> {
  const next = last.then(run)
  last = next
  return next
}

async function load() {
  const answer = await outcome(api.GET('/api/v1/autonomy'))
  if (answer.ok) read.value = answer.data
  else problem.value = answer
}

async function countWaiting() {
  const answer = await outcome(api.GET('/api/v1/autonomy/waiting'))
  if (answer.ok) offered.value = answer.data.cards
  else problem.value = answer
}

/** `gives`: the agent may decide more after it, so cards may wait for it now. */
function change(send: () => Parameters<typeof outcome>[0], gives = false) {
  return inTurn(async () => {
    problem.value = undefined
    handed.value = undefined
    const done = await outcome(send())
    if (!done.ok) problem.value = done
    await load()
    // An offer on the screen follows every later change.
    if (done.ok && (gives || offered.value > 0)) await countWaiting()
    return done.ok
  })
}

function handOver() {
  handing.value = true
  return inTurn(async () => {
    problem.value = undefined
    const done = await outcome(api.POST('/api/v1/autonomy/waiting'))
    if (done.ok) {
      offered.value = 0
      handed.value = done.data.cards
    } else problem.value = done
    handing.value = false
  })
}

/** An installation that waits for no review finishes agent cards without one. */
function sentence({ id, value }: Aspect) {
  if (id === 'review' && value === 'ask' && agents.value?.autonomy === 'full')
    return t('autonomy.aspects.review.askWithoutReview')
  return t(`autonomy.aspects.${id}.${value}`)
}

/** The mode that waits for the yes of the person, while something would be lost. */
const switching = ref<AutonomySettings['mode']>()
const switchTo = (mode: AutonomySettings['mode']) =>
  change(() => api.PUT('/api/v1/autonomy/mode', { body: { mode } }), mode !== 'limited')
function chooseMode(value: unknown) {
  const mode = levels.find((one) => one === value)
  const held = read.value
  if (!held || !mode || mode === held.mode) return
  // Another mode removes what was left to the agent by hand, not what asks.
  const set = [...held.aspects.filter((one) => one.changed), ...held.tools]
  if (set.some((one) => one.value === 'agent')) switching.value = mode
  else return switchTo(mode)
}
function confirmSwitch() {
  const mode = switching.value
  switching.value = undefined
  if (mode) return switchTo(mode)
}
const setAspect = (id: Aspect['id'], value: AspectValue | null) =>
  change(
    () => api.PUT('/api/v1/autonomy/aspects/{id}', { params: { path: { id } }, body: { value } }),
    value !== 'ask',
  )
const undoAll = () => change(() => api.DELETE('/api/v1/autonomy/changes'), true)
// Without its rule a tool may be the agent's to decide.
const setTool = (name: string, value: AspectValue | null) =>
  change(() => api.PUT('/api/v1/autonomy/tools', { body: { tool: name, value } }), value !== 'ask')

async function addTool() {
  const name = tool.value.trim()
  if (name === '') return
  if ((await setTool(name, 'ask')) && tool.value.trim() === name) tool.value = ''
}

function readAgain() {
  problem.value = undefined
  return inTurn(load)
}

/** The hub has one reason for a limit, and it is in English. */
const reason = (locked: string) =>
  locked === 'Set by your company' ? t('autonomy.setByCompany') : locked

useWhenSignedIn(() => {
  if (session.person?.id !== owner) {
    read.value = undefined
    tool.value = ''
    offered.value = 0
    handed.value = undefined
    switching.value = undefined
  }
  owner = session.person?.id
  problem.value = undefined
  return inTurn(load)
})

const fixed = computed(() => [
  { name: t('autonomy.money'), help: t('autonomy.moneyHelp') },
  { name: t('autonomy.access'), help: t('autonomy.accessHelp') },
])
const row =
  'grid gap-x-6 gap-y-2.5 border-b border-default py-3.5 sm:grid-cols-[minmax(0,1fr)_12.5rem] sm:items-center sm:py-2.5'
</script>

<template>
  <ScrollPage :title="t('autonomy.title')">
    <p class="max-w-prose text-muted">{{ t('autonomy.intro') }}</p>
    <ErrorNote
      v-if="refusal"
      :text="refusal"
      :actions="read ? undefined : [{ label: t('shell.retry'), onClick: readAgain }]"
    />
    <UModal
      :open="switching !== undefined"
      :title="t('autonomy.switchTitle', { mode: switching ? modeName(switching) : '' })"
      :description="t('autonomy.switchHelp')"
      :close="false"
      @update:open="switching = undefined"
    >
      <template #footer>
        <div class="ml-auto flex gap-2.5">
          <UButton color="neutral" variant="outline" @click="switching = undefined">
            {{ t('autonomy.cancel') }}
          </UButton>
          <UButton @click="confirmSwitch">{{ t('autonomy.switch') }}</UButton>
        </div>
      </template>
    </UModal>
    <template v-if="read">
      <div class="space-y-3">
        <URadioGroup
          :model-value="read.mode"
          :items="modes"
          :aria-label="t('autonomy.mode')"
          variant="card"
          :ui="{ fieldset: 'grid gap-3 lg:grid-cols-3', label: 'text-lg font-semibold' }"
          @update:model-value="chooseMode"
        >
          <template #description="{ item }">
            <span class="block">{{ item.help }}</span>
            <span v-if="item.risk" class="mt-1 block font-medium text-error">
              {{ item.risk }}
            </span>
            <span v-if="item.note" class="mt-1 block font-semibold text-lead">
              {{ item.note }}
            </span>
          </template>
        </URadioGroup>
        <UButton v-if="read.changes" color="neutral" variant="outline" size="sm" @click="undoAll">
          {{ t('autonomy.undoAll') }}
        </UButton>
        <div
          v-if="offered > 0"
          class="flex flex-wrap items-center gap-3 rounded-xl border border-default px-4 py-3"
        >
          <div class="grow basis-72">
            <p class="font-semibold text-highlighted">
              {{ t('autonomy.waiting', { n: numberText(offered) }, offered) }}
            </p>
            <p class="text-sm text-muted">{{ t('autonomy.waitingHelp') }}</p>
          </div>
          <UButton size="sm" :loading="handing" :disabled="handing" @click="handOver">
            {{ t('autonomy.handOver') }}
          </UButton>
          <UButton
            color="neutral"
            variant="outline"
            size="sm"
            :disabled="handing"
            @click="offered = 0"
          >
            {{ t('autonomy.leave') }}
          </UButton>
        </div>
        <p v-if="handed !== undefined" role="status" class="text-sm text-muted">
          {{ t('autonomy.handedOver', { n: numberText(handed) }, handed) }}
        </p>
      </div>

      <section>
        <h2>
          <UButton
            color="neutral"
            variant="link"
            :icon="open ? 'i-lucide-chevron-down' : 'i-lucide-chevron-right'"
            class="px-0 text-lg font-semibold text-highlighted"
            :aria-expanded="open"
            @click="open = !open"
          >
            {{ t('autonomy.fineTuning') }}
          </UButton>
        </h2>
        <p class="text-sm text-muted">
          {{ t('autonomy.fineTuningHelp', { n: numberText(read.aspects.length) }) }}
        </p>
        <div v-if="open" class="space-y-9 pt-5">
          <section v-for="group in groups" :key="group.id">
            <h3 class="font-semibold text-highlighted">
              {{ t(`autonomy.groups.${group.id}.title`) }}
            </h3>
            <p class="mb-2 text-sm text-muted">{{ t(`autonomy.groups.${group.id}.help`) }}</p>
            <div class="border-t border-default">
              <div
                v-for="aspect in group.aspects"
                :key="aspect.id"
                :data-aspect="aspect.id"
                :class="row"
              >
                <div class="min-w-0">
                  <span class="font-medium text-highlighted">
                    {{ t(`autonomy.aspects.${aspect.id}.title`) }}
                  </span>
                  <UButton
                    v-if="aspect.changed"
                    color="neutral"
                    variant="link"
                    size="xs"
                    icon="i-lucide-undo-2"
                    class="ml-2 py-0 align-baseline font-semibold text-lead"
                    :aria-label="
                      t('autonomy.backToMode', {
                        name: t(`autonomy.aspects.${aspect.id}.title`),
                      })
                    "
                    @click="setAspect(aspect.id, null)"
                  >
                    {{ t('autonomy.changed') }}
                  </UButton>
                  <UButton
                    v-else-if="
                      aspect.locked === null &&
                      aspect.value === 'ask' &&
                      ['review', 'final', 'machine'].includes(aspect.id)
                    "
                    color="neutral"
                    variant="link"
                    size="xs"
                    class="ml-2 py-0 align-baseline"
                    @click="setAspect(aspect.id, 'ask')"
                  >
                    {{ t('autonomy.keepAsking') }}
                  </UButton>
                  <p class="max-w-prose text-sm text-muted">
                    {{ sentence(aspect) }}
                  </p>
                </div>
                <div v-if="aspect.locked !== null" class="text-sm sm:text-right">
                  <p class="flex items-center gap-2 font-medium text-highlighted sm:justify-end">
                    <UIcon name="i-lucide-lock" class="size-4 text-muted" />
                    {{ t('autonomy.alwaysAsks') }}
                  </p>
                  <p class="text-muted">{{ reason(aspect.locked) }}</p>
                </div>
                <AutonomyChoice
                  v-else
                  :label="t(`autonomy.aspects.${aspect.id}.title`)"
                  :value="aspect.value"
                  @chosen="setAspect(aspect.id, $event)"
                />
              </div>
            </div>

            <div v-if="group.id === 'outside'" class="mt-6">
              <h3 class="font-semibold text-highlighted">{{ t('autonomy.singleTools') }}</h3>
              <p class="mb-2 text-sm text-muted">{{ t('autonomy.singleToolsHelp') }}</p>
              <ul class="border-t border-default">
                <li v-for="one in read.tools" :key="one.tool" :class="row">
                  <div class="flex min-w-0 items-center justify-between gap-2">
                    <code class="font-mono text-xs wrap-anywhere text-highlighted">{{
                      one.tool
                    }}</code>
                    <UButton
                      color="neutral"
                      variant="ghost"
                      size="sm"
                      icon="i-lucide-x"
                      :aria-label="t('autonomy.removeTool', { tool: one.tool })"
                      @click="setTool(one.tool, null)"
                    />
                  </div>
                  <AutonomyChoice
                    :label="one.tool"
                    :value="one.value"
                    @chosen="setTool(one.tool, $event)"
                  />
                </li>
              </ul>
              <form class="mt-3 flex flex-wrap gap-2" @submit.prevent="addTool">
                <UInput
                  v-model="tool"
                  :aria-label="t('autonomy.tool')"
                  :placeholder="t('autonomy.toolExample')"
                  :maxlength="200"
                  autocomplete="off"
                  spellcheck="false"
                  class="w-70 max-w-full"
                  :ui="{ base: 'font-mono' }"
                />
                <UButton type="submit" color="neutral" variant="outline">
                  {{ t('autonomy.addTool') }}
                </UButton>
              </form>
            </div>
          </section>
        </div>
      </section>
    </template>

    <DelegationDepthSetting />

    <PageSection :title="t('autonomy.fixedTitle')">
      <p class="text-sm text-muted">{{ t('autonomy.fixedHelp') }}</p>
      <dl class="border-t border-default text-sm">
        <div
          v-for="one in fixed"
          :key="one.name"
          class="grid gap-x-4 border-b border-default py-2 sm:grid-cols-[12.5rem_1fr]"
        >
          <dt class="font-medium text-highlighted">{{ one.name }}</dt>
          <dd>{{ one.help }}</dd>
        </div>
        <div class="grid gap-x-4 border-b border-default py-2 sm:grid-cols-[12.5rem_1fr]">
          <dt class="font-medium text-highlighted">{{ t('autonomy.approvers') }}</dt>
          <dd>
            {{ t('autonomy.approversHelp') }}
            <!-- Only an administrator sees the rules there. -->
            <ULink v-if="session.administrator" to="/approvals">
              {{ t('autonomy.seeRules') }}
            </ULink>
          </dd>
        </div>
      </dl>
    </PageSection>
  </ScrollPage>
</template>
