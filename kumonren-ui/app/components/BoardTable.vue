<script setup lang="ts">
import { taskStatus } from '~/utils/board'
import { t, numberText } from '~/utils/i18n'
const props = defineProps<{
  board: BoardAdapter
  tasks: BoardCard[]
  byId: ReadonlyMap<string, BoardCard>
}>()
const session = useSessionStore()
const selection = useBoardSelection()
const uid = useId()
const reasonId = (id: string) => `${uid}-${id}`

/** The red hand: a person has to look. */
const needsPerson = (task: BoardCard) => !!task.block || !!task.waits_for_person

/** The head of a status, or one of its tasks. */
type Row = { status: BoardCard['status']; count: number; task?: BoardCard }

const rows = computed<Row[]>(() =>
  statuses.flatMap((status) => {
    const group = props.tasks.filter((task) => task.status === status)
    if (!group.length) return []
    const count = group.length
    return [{ status, count }, ...group.map((task) => ({ status, count, task }))]
  }),
)

const columns = computed(() => [
  { id: 'select', header: t('boardTools.selectColumn') },
  { id: 'status', header: t('boards.status') },
  { id: 'task', header: t('boards.task') },
  { id: 'assignee', header: t('boards.assignee') },
  { id: 'holds', header: t('boards.holds') },
])

// Each row is a grid of its own, so that a narrow screen can put it on two lines.
const grid =
  'grid grid-cols-[1.75rem_1.75rem_minmax(0,1fr)] items-center gap-x-3 px-4 md:grid-cols-[1.75rem_1.75rem_minmax(0,1fr)_10rem_minmax(0,1.1fr)] md:px-8'
</script>

<template>
  <p v-if="!tasks.length" class="px-4 py-6 md:px-8">{{ t('boards.noTasks') }}</p>
  <UTable
    v-else
    :data="rows"
    :columns="columns"
    :get-row-id="(row: Row) => row.task?.id ?? row.status"
    :ui="{
      root: 'overflow-visible',
      base: 'block min-w-0',
      thead: 'block max-md:hidden',
      tbody: 'block',
      separator: 'hidden',
      tr: ['relative', grid],
      th: 'px-0 py-2 text-sm font-normal text-muted',
      td: 'min-w-0 p-0 py-2 text-sm whitespace-normal text-default max-md:py-1 max-md:nth-[n+4]:col-start-3',
    }"
    :meta="{
      class: {
        tr: (row) =>
          row.original.task
            ? selection?.has(row.original.task.id)
              ? 'border-b border-default ring-2 ring-primary ring-inset hover:bg-elevated'
              : 'border-b border-default hover:bg-elevated'
            : 'border-b border-default bg-elevated !flex',
      },
    }"
  >
    <template #select-header>
      <span class="sr-only">{{ t('boardTools.selectColumn') }}</span>
    </template>
    <template #select-cell="{ row }">
      <CardCheckbox
        v-if="row.original.task"
        :task="row.original.task"
        :describedby="
          selection?.reason(row.original.task.id) ? reasonId(row.original.task.id) : undefined
        "
      />
      <!-- A head of a status keeps the place, so that its mark lines up. -->
      <span v-else class="block w-7" />
    </template>
    <template #status-header>
      <span class="sr-only">{{ t('boards.status') }}</span>
    </template>
    <template #status-cell="{ row }">
      <TaskMark :status="row.original.status" class="mx-1 block" />
      <span v-if="row.original.task" class="sr-only">{{ taskStatus(row.original.status) }}</span>
    </template>
    <template #task-cell="{ row }">
      <NuxtLink
        v-if="row.original.task"
        :to="board.taskPath(row.original.task.id)"
        class="text-base wrap-anywhere after:absolute after:inset-0 focus-visible:after:outline-2 focus-visible:after:-outline-offset-2"
        :class="[
          row.original.status === 'blocked' || row.original.status === 'review'
            ? 'font-semibold'
            : 'font-medium',
          row.original.status === 'cancelled' ? 'text-muted line-through' : 'text-highlighted',
        ]"
        >{{ row.original.task.title }}</NuxtLink
      >
      <PriorityBadge v-if="row.original.task" :priority="row.original.task.priority" class="ml-2" />
      <span
        v-if="row.original.task"
        class="ml-2 inline-flex items-center gap-1 whitespace-nowrap text-muted"
      >
        <UIcon name="i-lucide-message-square" class="size-4" />
        {{
          t(
            'boards.commentsCount',
            { n: numberText(row.original.task.comment_count) },
            row.original.task.comment_count,
          )
        }}
      </span>
      <div v-else class="flex items-center gap-2 font-semibold">
        <h2 :class="row.original.status === 'blocked' ? 'text-error' : 'text-highlighted'">
          {{ taskStatus(row.original.status) }}
        </h2>
        <UBadge
          :color="row.original.status === 'blocked' ? 'error' : 'neutral'"
          class="tabular-nums"
          aria-hidden="true"
          >{{ numberText(row.original.count) }}</UBadge
        >
      </div>
      <CardModelLabel
        v-if="row.original.task"
        :task="row.original.task"
        :setting="board.models.setting.value"
      />
      <p
        v-if="row.original.task && selection?.reason(row.original.task.id)"
        :id="reasonId(row.original.task.id)"
        class="text-sm wrap-anywhere text-error"
      >
        {{ selection.reason(row.original.task.id) }}
      </p>
    </template>
    <template #assignee-cell="{ row }">
      <span v-if="row.original.task" class="flex items-center gap-2">
        <FaceMark
          :name="markName(row.original.task.assignee, board.agentName, session.person)"
          size="xs"
        />
        <span class="truncate" :class="row.original.task.assignee === null && 'text-muted'">{{
          assigneeName(row.original.task.assignee, session.person?.id, board.personal)
        }}</span>
      </span>
    </template>
    <template #holds-cell="{ row }">
      <span
        v-if="row.original.task"
        class="wrap-anywhere"
        :class="needsPerson(row.original.task) ? 'text-error' : 'text-muted'"
      >
        <UIcon
          v-if="needsPerson(row.original.task)"
          name="i-lucide-hand"
          class="mr-1.5 inline-block size-4 align-text-bottom"
        />{{ taskHold(row.original.task, byId) }}
      </span>
    </template>
  </UTable>
</template>
