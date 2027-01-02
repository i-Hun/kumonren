<script setup lang="ts">
import DelegationDepthSetting from '~/components/DelegationDepthSetting.vue'
import { numberText, t } from '~/utils/i18n'
import { modes as levels, type Aspect } from '~/utils/autonomy'
import { useSessionStore } from '~/stores/session'

const session = useSessionStore()
const agents = useAgents()
const open = ref(false)
const {
  read,
  fresh,
  problem,
  readAgain,
  switching,
  chooseMode,
  confirmSwitch,
  setAspect,
  undoAll,
  tool,
  setTool,
  addTool,
  offered,
  handed,
  handing,
  handOver,
} = usePersonalAutonomy()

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

/** An installation that waits for no review finishes agent cards without one. */
function sentence({ id, value }: Aspect) {
  const level = agents.value?.autonomy
  if (id === 'review' && value === 'ask' && (level === 'full' || level === 'critical'))
    return t('autonomy.aspects.review.askWithoutReview')
  return t(`autonomy.aspects.${id}.${value}`)
}

/** The hub has one reason for a limit, and it is in English. */
const reason = (locked: string) =>
  locked === 'Set by your company' ? t('autonomy.setByCompany') : locked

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
      :actions="fresh ? undefined : [{ label: t('shell.retry'), onClick: readAgain }]"
    />
    <UModal
      :open="switching !== undefined"
      :title="t('autonomy.switchTitle', { mode: switching ? modeName(switching.mode) : '' })"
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
