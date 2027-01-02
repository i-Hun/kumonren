<script setup lang="ts">
import { t } from '~/utils/i18n'
const { board } = defineProps<{ board: BoardAdapter }>()
const tasks = shallowRef<BoardCard[]>()
const plans = shallowRef<HeldPlan[]>([])
const asks = ref<boolean>()
const missing = ref(false)
const problem = shallowRef<() => string>()
const refusal = shallowRef<() => string>()
const route = useRoute()
const views = computed(
  () =>
    [
      { value: 'board', label: t('boards.board'), icon: 'i-lucide-columns-3' },
      { value: 'graph', label: t('boards.graph'), icon: 'i-lucide-workflow' },
      { value: 'table', label: t('boards.table'), icon: 'i-lucide-table' },
    ] as const,
)
const view = computed(
  () => views.value.find((item) => item.value === route.query.view)?.value ?? 'board',
)
const cancelled = ref(false)
const panel = shallowRef<BoardCard | 'create' | 'draft'>()
const session = useSessionStore()
const prompt = shallowRef<{ task: BoardCard; action: LaneAction }>()
const dragging = shallowRef<BoardCard>()
const busy = ref(false)
const actionKeys = retryKeys()
const orderKeys = retryKeys()
const planKeys = retryKeys()
let asked = 0

const held = computed(() => new Set(plans.value.flatMap((plan) => plan.cards)))
const byId = computed(() => new Map(tasks.value?.map((task) => [task.id, task])))
const filter = computed(() => filterOf(route.query))
// Asking for cancelled cards shows them without the button.
const withCancelled = computed(() => cancelled.value || filter.value.state === 'cancelled')
const visible = computed(() =>
  (tasks.value ?? []).filter(
    (task) => (withCancelled.value || task.status !== 'cancelled') && matches(task, filter.value),
  ),
)
const noMatch = computed(() => !!tasks.value && isFiltering(filter.value) && !visible.value.length)
provideBoardSelection(() => visible.value)
const area = useTemplateRef('area')
const columns = computed(() => {
  const groups = new Map<Lane, BoardCard[]>()
  for (const lane of Object.keys(laneTitles) as Lane[]) {
    if (lane === 'draft' && !board.personal) continue
    if (withCancelled.value || lane !== 'cancelled') groups.set(lane, [])
  }
  for (const task of visible.value) groups.get(laneOf(task, board.personal))!.push(task)
  return groups
})

/** The height of the bulk bar: the lists leave this much room below their cards. */
function makeRoom(height: number) {
  area.value?.style.setProperty('--bulk-bar', `${height}px`)
  // The bar may have come over what has the focus: its own checkbox, for one.
  const at = document.activeElement
  if (height && at?.closest('[data-column], table')) at.scrollIntoView({ block: 'nearest' })
}

function selectView(value: (typeof views.value)[number]['value']) {
  return navigateTo({ path: route.path, query: { ...route.query, view: value }, hash: route.hash })
}

async function load(idle = false) {
  if (dragging.value) return
  const mine = ++asked
  const read = await board.list(idle)
  if (mine !== asked) return
  missing.value = !read.ok && read.status === 404
  if (missing.value) {
    tasks.value = undefined
    plans.value = []
    asks.value = undefined
    panel.value = undefined
    prompt.value = undefined
  }
  if (read.ok) {
    tasks.value = read.data.tasks
    board.people.cover(read.data.tasks.map((task) => task.assignee))
    plans.value = read.data.plans ?? []
    asks.value = read.data.ask_before_plan
    // After reconciliation a gesture is relative to this order, not the old one.
    orderKeys.clear()
  }
  problem.value = read.ok || missing.value ? undefined : () => problemText(read)
}

function drag(task?: BoardCard) {
  if (task) ++asked
  dragging.value = task
}

function refused(column: Lane) {
  refusal.value = () => t('boards.moveRefused', { column: laneTitles[column] })
}

function move(move: BoardMove) {
  if (busy.value) return
  refusal.value = undefined
  if ('action' in move && needsConfirmation(move.task, move.action)) prompt.value = move
  else void send(move, '')
}

function send(move: BoardMove, text: string) {
  const id = move.task.id
  if ('order' in move) return write({ id, order: move.order })
  if (!session.person) return
  return write({ id, action: laneRequest(move.task, move.action, text, session.person.id) })
}

async function write(
  press: { id: string; order: OrderRequest } | { id: string; action: ActionRequest },
) {
  if (busy.value) return
  busy.value = true
  refusal.value = undefined
  prompt.value = undefined
  ++asked
  const keys = 'order' in press ? orderKeys : actionKeys
  const key = keys.of(press)
  const read =
    'order' in press
      ? await board.order(press.id, press.order, key)
      : await board.act(press.id, press.action, key)
  keys.answered(press, read.ok ? 200 : read.status)
  if (!read.ok) await showTaskRefusal(read, board.models, refusal)
  await load()
  busy.value = false
}

async function changePlans(press: unknown, change: (key: string) => Promise<Outcome<unknown>>) {
  if (busy.value) return
  busy.value = true
  refusal.value = undefined
  ++asked
  const done = await change(planKeys.of(press))
  planKeys.answered(press, done.ok ? 200 : done.status)
  if (!done.ok) refusal.value = () => problemText(done)
  await load()
  busy.value = false
}

function created(ok: boolean) {
  if (ok) panel.value = undefined
  void load()
}

useBoardRefresh(
  () => !dragging.value && !busy.value && !missing.value && (!!tasks.value || !!problem.value),
  () => load(true),
)
useWhenSignedIn(load)
useWhenSignedIn(board.models.load)
useWhenSignedIn(board.people.load)
onBeforeUnmount(() => ++asked)
</script>

<template>
  <NotFound v-if="missing" />
  <PageFrame v-else :title="board.title">
    <template #action><slot name="action" /></template>
    <template #below>
      <div class="flex flex-wrap items-center gap-2 py-1">
        <UFieldGroup>
          <UButton
            v-for="item in views"
            :key="item.value"
            :aria-pressed="view === item.value"
            :variant="view === item.value ? 'solid' : 'outline'"
            :color="view === item.value ? 'primary' : 'neutral'"
            :disabled="!!dragging"
            :icon="item.icon"
            :label="item.label"
            @click="selectView(item.value)"
          />
        </UFieldGroup>
        <BoardModelSetting :source="board.models" @answered="load()" />
        <BoardPlanCreate
          v-if="board.plan"
          :plan="board.plan"
          :models="board.models"
          @answered="load()"
        />
        <UButton
          color="neutral"
          variant="ghost"
          :disabled="!!dragging"
          @click="cancelled = !cancelled"
          >{{ cancelled ? t('boards.hideCancelled') : t('boards.showCancelled') }}</UButton
        >
      </div>
      <BoardFilters v-if="tasks" :tasks="tasks" :people="board.people" :personal="board.personal" />
      <BoardPlans
        v-if="board.plans && asks !== undefined"
        :plans="plans"
        :ask="asks"
        :busy="busy"
        @graph="selectView('graph')"
        @answer="
          (project, action) =>
            changePlans({ project, action }, (key) => board.plans!.answer(project, action, key))
        "
        @ask="(value) => changePlans({ ask: value }, (key) => board.plans!.ask(value, key))"
      />
      <ErrorNote v-if="refusal" :text="refusal()" />
      <ErrorNote v-if="problem" :text="problem()" />
    </template>
    <!-- One child for the middle row of the frame: the columns take what the others leave. -->
    <div ref="area" tabindex="-1" class="relative flex min-h-0 flex-col">
      <p v-if="noMatch" role="status" class="px-4 py-6 md:px-8">{{ t('boardTools.noMatch') }}</p>
      <p v-if="!tasks" role="status" class="px-4 py-6 text-muted md:px-8">
        {{ problem ? t('boards.retry') : t('boards.loading') }}
      </p>
      <BoardGraph
        v-else-if="view === 'graph'"
        class="flex-1"
        :people="board.people"
        :personal="board.personal"
        :tasks="visible"
        :busy="busy"
        @open="panel = $event"
        @change="write"
      />
      <div
        v-else-if="view === 'table'"
        class="min-h-0 scroll-pb-[calc(1.5rem+var(--bulk-bar,0px))] overflow-y-auto pb-[calc(1.5rem+var(--bulk-bar,0px))]"
      >
        <BoardTable v-if="!noMatch" :board="board" :tasks="visible" :by-id="byId" />
        <div class="max-w-column px-4 py-6 md:px-8">
          <TaskCreate :board="board" :tasks="tasks" @answered="created" />
        </div>
      </div>
      <div
        v-else-if="view === 'board'"
        class="flex min-h-0 flex-1 gap-3 overflow-x-auto p-4 md:px-8"
        role="group"
        :aria-label="t('boards.taskColumns')"
        tabindex="0"
      >
        <BoardColumn
          v-for="[lane, cards] in columns"
          :key="lane"
          :board="board"
          :column="lane"
          :tasks="cards"
          :by-id="byId"
          :held="held"
          :busy="busy"
          :dragging="dragging"
          @drag="drag"
          @move="move"
          @refused="refused"
          @open="panel = $event"
          @add="panel = lane === 'draft' ? 'draft' : 'create'"
        />
      </div>
      <!-- Mounted over every view, so that the chosen action, the note and the keys stay. -->
      <BulkActions
        v-if="tasks"
        :board="board"
        :tasks="visible"
        :shown="view !== 'graph'"
        :class="dragging && 'pointer-events-none'"
        @answered="load()"
        @height="makeRoom"
        @left="area?.focus()"
      />
    </div>
    <TaskSlideover
      v-if="panel && tasks"
      :board="board"
      :task="typeof panel === 'string' ? undefined : (byId.get(panel.id) ?? panel)"
      :draft="panel === 'draft'"
      :snapshot="tasks"
      @close="panel = undefined"
      @answered="load()"
    >
      <TaskCreate :board="board" :tasks="tasks" :draft="panel === 'draft'" @answered="created" />
    </TaskSlideover>
    <BoardMoveDialog
      v-if="prompt"
      :task="prompt.task"
      :action="prompt.action"
      :setting="board.models.setting.value"
      @cancel="prompt = undefined"
      @confirm="send(prompt, $event)"
    />
  </PageFrame>
</template>
