<script setup lang="ts">
import { taskStatus } from '~/utils/board'
import { t, interfaceLocale, numberText } from '~/utils/i18n'
import { useGraphLink } from '~/composables/useGraphLink'

const props = defineProps<{ tasks: BoardCard[]; busy: boolean; personal: boolean }>()
const emit = defineEmits<{
  open: [task: BoardCard]
  change: [press: { id: string; action: { action: 'link' | 'unlink'; waits_for: string[] } }]
}>()
const session = useSessionStore()
const viewport = useTemplateRef('viewport')
const root = ref('')
const search = ref('')
const selected = ref('')
const graph = computed(() => boardGraph(props.tasks, root.value))
const { source, preview, begin, draw, drop, lostCapture, choose, cancel } = useGraphLink(
  viewport,
  () => graph.value.columns,
  (from, to) => change('link', from, to),
)
const active = computed(() => graph.value.cards.get(selected.value))
const upstream = computed(() => reachable(graph.value.parents, selected.value))
const downstream = computed(() => reachable(graph.value.children, selected.value))
const connections = computed(() => [
  { label: t('boards.waitsFor'), ids: active.value?.waits_for ?? [], incoming: true },
  {
    label: t('boards.requiredBy'),
    ids: graph.value.children.get(selected.value) ?? [],
    incoming: false,
  },
])
const matches = computed(() => {
  const term = search.value.trim().toLowerCase()
  return props.tasks.filter(
    (task) => graph.value.cards.has(task.id) && task.title.toLowerCase().includes(term),
  )
})

function title(id: string) {
  return graph.value.cards.get(id)?.title ?? id
}

async function trace(event: MouseEvent, id: string) {
  const button = event.currentTarget as HTMLButtonElement
  selected.value = selected.value === id ? '' : id
  if (!selected.value) return
  await nextTick()
  button.scrollIntoView({ block: 'nearest', inline: 'nearest' })
}

async function jump(id: string) {
  selected.value = id
  await nextTick()
  const node = viewport.value?.querySelector<HTMLElement>(`[data-card="${CSS.escape(id)}"]`)
  node?.scrollIntoView({ block: 'center', inline: 'center' })
  node?.querySelector<HTMLButtonElement>(source.value ? '[data-link]' : '[data-trace]')?.focus()
}

function find() {
  const next = matches.value.findIndex((task) => task.id === selected.value) + 1
  const match = matches.value[next] ?? matches.value[0]
  if (match) jump(match.id)
}

function change(action: 'link' | 'unlink', from: string, to: string) {
  source.value = ''
  selected.value = to
  emit('change', { id: to, action: { action, waits_for: [from] } })
}

watch(graph, ({ cards }) => {
  if (!cards.has(root.value)) root.value = ''
  if (!cards.has(selected.value)) selected.value = ''
  if (source.value && !cards.has(source.value)) cancel()
})
</script>

<template>
  <div class="flex min-h-0 flex-col text-sm" @keydown.esc="cancel">
    <div class="flex flex-wrap items-center gap-2 px-4 pt-3 md:px-8">
      <label v-if="!personal" class="flex min-w-0 items-center gap-2">
        {{ t('boards.project') }}
        <select
          v-model="root"
          :aria-label="t('boards.completionCard')"
          class="min-w-0 max-w-56 rounded-md border border-accented bg-default px-2 py-1.5"
          @change="cancel"
        >
          <option value="">{{ t('boards.allCards') }}</option>
          <option v-for="task in tasks" :key="task.id" :value="task.id">{{ task.title }}</option>
        </select>
      </label>
      <form class="flex min-w-0 items-center gap-2" @submit.prevent="find">
        <UInput
          v-model="search"
          type="search"
          :aria-label="t('boards.findCard')"
          :placeholder="t('boards.findCard')"
          icon="i-lucide-search"
          class="min-w-0"
        />
        <UButton type="submit" variant="outline" color="neutral" :disabled="!matches.length">{{
          t('boards.jump')
        }}</UButton>
        <span v-if="search" role="status" class="shrink-0 text-muted">{{
          t('boards.matches', { n: numberText(matches.length) })
        }}</span>
      </form>
      <span class="ml-auto text-muted tabular-nums"
        >{{ t('boards.cardCount', { n: numberText(graph.cards.size) }, graph.cards.size) }} ·
        {{ t('boards.steps', { n: numberText(graph.columns.length) }, graph.columns.length) }}</span
      >
    </div>
    <div role="status" class="flex items-center gap-2 px-4 py-2 text-muted md:px-8">
      <template v-if="source">
        <span class="truncate"
          >{{ t('boards.chooseDependent') }} <strong>{{ title(source) }}</strong>.</span
        >
        <UButton size="sm" color="neutral" variant="outline" @click="cancel">{{
          t('boards.cancelLink')
        }}</UButton>
      </template>
      <span v-else-if="!tasks.length">{{ t('boards.noCards') }}</span>
      <span v-else
        >{{ t('boards.linkInstructions')
        }}<span class="max-md:hidden"> {{ t('boards.dragInstructions') }}</span></span
      >
    </div>
    <div class="relative min-h-0 flex-1">
      <BoardGraphLines
        :viewport="viewport"
        :children="graph.children"
        :selected="selected"
        :upstream="upstream"
        :downstream="downstream"
        :preview="preview"
      />
      <div
        ref="viewport"
        v-memo="[graph, selected, source, busy, session.person?.id, interfaceLocale()]"
        role="region"
        :aria-label="t('boards.dependencies')"
        tabindex="0"
        class="relative flex size-full flex-col gap-6 overflow-auto px-4 pt-2 pb-6 md:flex-row md:gap-16 md:px-8"
      >
        <section
          v-for="(column, step) in graph.columns"
          :key="step"
          class="flex shrink-0 flex-col gap-4 md:w-60 md:gap-8"
        >
          <h2
            class="flex items-center justify-between border-b border-default pb-2 font-semibold text-highlighted"
          >
            {{ t('boards.step', { n: numberText(step + 1) }) }}
            <span class="font-normal text-muted">{{ numberText(column.length) }}</span>
          </h2>
          <article
            v-for="task in column"
            :key="task.id"
            :aria-label="task.title"
            :data-card="task.id"
            :data-step="step"
            class="relative flex shrink-0 flex-col gap-1 rounded-lg border p-3 md:h-44"
            :class="
              selected === task.id
                ? 'border-lead bg-selected'
                : upstream.has(task.id) || downstream.has(task.id)
                  ? 'border-lead'
                  : 'border-default hover:border-accented'
            "
          >
            <span
              v-if="selected === task.id"
              class="absolute inset-y-2 left-0 w-0.75 rounded-md bg-lead"
            />
            <div class="flex items-center gap-1.5 text-xs text-muted">
              <TaskMark :status="task.status" />
              <span :class="task.status === 'blocked' && 'text-error'">{{
                taskStatus(task.status)
              }}</span>
              <span
                v-if="graph.blockers.has(task.id)"
                class="ml-auto font-semibold text-highlighted"
                >{{ t('boards.blocks', { n: numberText(graph.blockers.get(task.id)!) }) }}</span
              >
            </div>
            <button
              type="button"
              :aria-label="t('boards.openTask', { title: task.title })"
              :title="task.title"
              class="line-clamp-2 cursor-pointer text-left text-base font-semibold wrap-anywhere text-highlighted hover:underline"
              @click="emit('open', task)"
            >
              {{ task.title }}
            </button>
            <div class="text-xs text-muted">
              <span class="block truncate"
                ><span class="sr-only">{{ t('boards.assignee') }}: </span
                >{{ assigneeName(task.assignee, session.person?.id, personal) }}</span
              >
              <span class="sr-only">{{ t('boards.model') }}: </span>
              <CardModelLabel :task="task" compact />
            </div>
            <p class="text-xs wrap-anywhere text-muted md:sr-only">
              {{
                t('boards.dependencyDetails', {
                  parents: task.waits_for.map(title).join(', ') || t('boards.none'),
                  children: graph.children.get(task.id)?.map(title).join(', ') || t('boards.none'),
                })
              }}
            </p>
            <div class="mt-auto flex items-center justify-between gap-2">
              <button
                type="button"
                data-trace
                :aria-label="t('boards.traceTask', { title: task.title })"
                :aria-pressed="selected === task.id"
                class="cursor-pointer rounded-md px-2 py-1.5 font-medium text-lead hover:bg-elevated"
                @click="trace($event, task.id)"
              >
                {{
                  upstream.has(task.id)
                    ? t('boards.upstream')
                    : downstream.has(task.id)
                      ? t('boards.downstream')
                      : selected === task.id
                        ? t('boards.tracing')
                        : t('boards.trace')
                }}
              </button>
              <button
                type="button"
                data-link
                :disabled="busy"
                :aria-label="
                  source === task.id
                    ? t('boards.cancelLinkFrom', { title: task.title })
                    : source
                      ? t('boards.linkTo', { title: task.title })
                      : t('boards.linkFrom', { title: task.title })
                "
                class="flex touch-none items-center gap-1 rounded-md border border-accented px-2 py-1.5 font-medium select-none hover:bg-elevated disabled:opacity-45 md:cursor-crosshair"
                @pointerdown="begin($event, task.id)"
                @pointermove="draw"
                @pointercancel="lostCapture"
                @lostpointercapture="lostCapture"
                @pointerup="drop"
                @click="choose($event, task.id)"
              >
                {{
                  source === task.id
                    ? t('boards.cancel')
                    : source
                      ? t('boards.linkTarget')
                      : t('boards.link')
                }}
                <span aria-hidden="true">→</span>
              </button>
            </div>
          </article>
        </section>
      </div>
    </div>
    <section
      v-if="active"
      :aria-label="t('boards.connections', { title: active.title })"
      class="max-h-48 overflow-auto border-t border-default px-4 py-2 md:px-8"
    >
      <div class="flex items-center justify-between gap-2">
        <h2 class="truncate font-semibold text-highlighted">{{ active.title }}</h2>
        <UButton
          color="neutral"
          variant="ghost"
          icon="i-lucide-x"
          :aria-label="t('boards.clearSelection')"
          @click="selected = ''"
        />
      </div>
      <div
        v-for="group in connections"
        :key="group.label"
        class="flex flex-wrap items-center gap-2 py-1"
      >
        <span class="text-muted"
          >{{ group.label }}:<template v-if="!group.ids.length">
            {{ t('boards.none') }}</template
          ></span
        >
        <div v-for="id in group.ids" :key="id" class="flex min-w-0 items-center gap-1">
          <button
            v-if="graph.cards.has(id)"
            class="cursor-pointer truncate text-lead underline"
            @click="jump(id)"
          >
            {{ title(id) }}
          </button>
          <span v-else class="truncate">{{ t('boards.hidden', { id }) }}</span>
          <UButton
            color="neutral"
            variant="ghost"
            size="sm"
            icon="i-lucide-unlink"
            :disabled="busy"
            :aria-label="
              t('boards.removeLink', {
                from: group.incoming ? title(id) : active.title,
                to: group.incoming ? active.title : title(id),
              })
            "
            @click="
              group.incoming ? change('unlink', id, selected) : change('unlink', selected, id)
            "
          />
        </div>
      </div>
    </section>
  </div>
</template>
