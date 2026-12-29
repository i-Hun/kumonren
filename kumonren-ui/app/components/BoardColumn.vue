<script setup lang="ts">
import { t, numberText } from '~/utils/i18n'
import Sortable from 'sortablejs'

const props = defineProps<{
  board: BoardAdapter
  column: Lane
  tasks: BoardCard[]
  byId: ReadonlyMap<string, BoardCard>
  held: ReadonlySet<string>
  busy: boolean
  dragging?: BoardCard
}>()
const emit = defineEmits<{
  add: []
  open: [task: BoardCard]
  move: [move: BoardMove]
  drag: [task?: BoardCard]
  refused: [lane: Lane]
}>()
const session = useSessionStore()
const list = useTemplateRef('list')
const unavailable = computed(() => {
  const task = props.dragging
  if (!task || laneOf(task, props.board.personal) === props.column) return false
  return !laneMoves(task, session.person?.id ?? '', props.board.personal)[props.column]
})
let sortable: Sortable | undefined
let nextCard: Element | null = null
let chosen: BoardCard | undefined

function end(event: Sortable.SortableEvent & { originalEvent?: MouseEvent | TouchEvent }) {
  const { item, from, to, oldIndex, newIndex, originalEvent } = event
  // Sortable owns the node only for the gesture. Vue must see its original tree
  // even when the hub refuses the move or a dialog is cancelled.
  from.insertBefore(item, nextCard)
  const task = chosen
  chosen = undefined
  emit('drag')
  if (!task || props.busy) return
  // A rejected lane leaves Sortable's `to` pointing at the last valid lane.
  const point =
    originalEvent && 'changedTouches' in originalEvent
      ? originalEvent.changedTouches[0]
      : originalEvent
  if (point) {
    const over = document
      .elementFromPoint(point.clientX, point.clientY)
      ?.closest<HTMLElement>('[data-lane]')
    if (!over) return
    if (over.getAttribute('aria-disabled') === 'true') {
      emit('refused', over.dataset.lane as Lane)
      return
    }
    if (!over.contains(to)) return
  }
  if (from !== to) {
    const moves = laneMoves(task, session.person?.id ?? '', props.board.personal)
    const action = moves[to.dataset.column as Lane]
    if (action) emit('move', { task, action })
    return
  }
  if (newIndex === undefined || oldIndex === undefined || oldIndex === newIndex) return
  const anchor = props.tasks[newIndex]
  if (anchor)
    emit('move', {
      task,
      order: {
        column: props.column,
        anchor: anchor.id,
        side: newIndex < oldIndex ? 'before' : 'after',
      },
    })
}

onMounted(() => {
  sortable = Sortable.create(list.value!, {
    group: { name: props.board.key, put: () => !unavailable.value && !props.busy },
    handle: '[data-grip]',
    direction: 'vertical',
    disabled: props.busy,
    ghostClass: 'opacity-45',
    fallbackOnBody: true,
    onChoose(event) {
      nextCard = event.item.nextElementSibling
      chosen = props.tasks.find((task) => task.id === event.item.dataset.id)
      emit('drag', chosen)
    },
    onUnchoose() {
      // A press without dragging fires no end event.
      emit('drag')
    },
    onEnd: end,
  })
})
watch(
  () => props.busy,
  (busy) => sortable?.option('disabled', busy),
)
onBeforeUnmount(() => sortable?.destroy())
</script>

<template>
  <section
    :data-lane="column"
    :aria-label="laneTitles[column]"
    :aria-disabled="unavailable"
    class="flex min-h-0 min-w-60 flex-1 flex-col rounded-xl bg-desk"
    :class="unavailable && 'opacity-45'"
  >
    <header class="flex items-center gap-2 px-3 py-2">
      <TaskMark :status="column" :class="column === 'running' && 'motion-safe:animate-none'" />
      <h2 class="font-semibold text-highlighted">{{ laneTitles[column] }}</h2>
      <UBadge class="tabular-nums">{{ numberText(tasks.length) }}</UBadge>
      <UButton
        class="ml-auto"
        color="neutral"
        variant="ghost"
        icon="i-lucide-plus"
        :aria-label="column === 'draft' ? t('personalBoard.addToDrafts') : t('boards.addToTodo')"
        :title="column === 'draft' ? t('personalBoard.addToDrafts') : t('boards.addToTodo')"
        :disabled="busy || !!dragging"
        @click="emit('add')"
      />
    </header>
    <p v-if="unavailable" class="px-3 text-xs">{{ t('boards.moveUnavailable') }}</p>
    <ul
      ref="list"
      :data-column="column"
      class="min-h-20 flex-1 space-y-2 overflow-y-auto px-2 pt-1 scroll-pb-[calc(0.75rem+var(--bulk-bar,0px))] pb-[calc(0.75rem+var(--bulk-bar,0px))]"
    >
      <BoardTaskCard
        v-for="(task, index) in tasks"
        :key="task.id"
        :board="board"
        :task="task"
        :previous="tasks[index - 1]"
        :next="tasks[index + 1]"
        :hold="held.has(task.id) ? t('boards.waitsStart') : taskHold(task, byId)"
        :progress="partsDone(task, byId)"
        :busy="busy"
        @open="emit('open', $event)"
        @move="emit('move', $event)"
      />
    </ul>
  </section>
</template>
