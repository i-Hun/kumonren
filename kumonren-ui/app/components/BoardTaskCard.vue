<script setup lang="ts">
import { taskStatus } from '~/utils/board'
import { t, numberText } from '~/utils/i18n'
import type { DropdownMenuItem } from '@nuxt/ui'

const props = defineProps<{
  board: BoardAdapter
  task: BoardCard
  hold: string
  progress: string
  previous?: BoardCard
  next?: BoardCard
  busy: boolean
}>()
const emit = defineEmits<{ open: [task: BoardCard]; move: [move: BoardMove] }>()
const session = useSessionStore()
const selection = useBoardSelection()
const selected = computed(() => !!selection?.has(props.task.id))
// Where a mouse can hover, the checkbox waits for it until a card is selected.
const quiet = computed(() => !selection?.picked.value.length)
const reason = computed(() => selection?.reason(props.task.id))
const reasonId = useId()
const attention = computed(() => !!props.task.block || props.task.waits_for_person)
const menu = computed(() => {
  const { task, previous, next } = props
  const moves = laneMoves(task, session.person?.id ?? '', props.board.personal)
  const column = laneOf(task, props.board.personal)
  const items: DropdownMenuItem[] = []
  for (const target of Object.keys(moves) as Lane[]) {
    const action = moves[target]!
    items.push({
      label: `${moveLabels[action]} → ${laneTitles[target]}`,
      onSelect: () => emit('move', { task, action }),
    })
  }
  if (previous)
    items.push({
      label: t('boards.moveUp'),
      icon: 'i-lucide-arrow-up',
      onSelect: () =>
        emit('move', { task, order: { column, anchor: previous.id, side: 'before' } }),
    })
  if (next)
    items.push({
      label: t('boards.moveDown'),
      icon: 'i-lucide-arrow-down',
      onSelect: () => emit('move', { task, order: { column, anchor: next.id, side: 'after' } }),
    })
  return items
})
</script>

<template>
  <UCard
    as="li"
    class="group relative"
    :class="selected ? 'ring-2 ring-primary' : 'hover:ring-accented'"
    :data-id="task.id"
  >
    <div class="flex items-center gap-0.5 text-xs text-muted">
      <span
        data-grip
        role="img"
        :aria-label="t('boards.dragTask', { title: task.title })"
        class="relative z-10 -ml-2 grid size-7 shrink-0 cursor-grab touch-none place-items-center rounded-md hover:bg-elevated active:cursor-grabbing"
      >
        <UIcon name="i-lucide-grip-vertical" class="size-5" />
      </span>
      <!-- Takes what the grip and the pair at the right leave, and wraps inside it. -->
      <div class="flex min-w-0 flex-1 flex-wrap items-center gap-1">
        <span class="flex min-w-0 items-center gap-1">
          <TaskMark :status="task.status" />
          <span class="min-w-0 wrap-anywhere" :class="task.status === 'blocked' && 'text-error'">{{
            taskStatus(task.status)
          }}</span>
        </span>
        <PriorityBadge :priority="task.priority" />
      </div>
      <div class="flex shrink-0 items-center">
        <UDropdownMenu v-if="menu.length" :items="menu">
          <UButton
            class="relative z-10"
            color="neutral"
            variant="ghost"
            size="sm"
            icon="i-lucide-ellipsis"
            :aria-label="t('boards.moveTask', { title: task.title })"
            :disabled="busy"
          />
        </UDropdownMenu>
        <CardCheckbox
          :task="task"
          :describedby="reason ? reasonId : undefined"
          :class="
            quiet &&
            '[@media(hover:hover)]:opacity-0 group-focus-within:opacity-100 group-hover:opacity-100'
          "
        />
      </div>
    </div>
    <NuxtLink v-slot="{ href }" :to="board.taskPath(task.id)" custom>
      <a
        :href="href ?? undefined"
        class="my-2 block font-semibold wrap-anywhere text-highlighted after:absolute after:inset-0 focus-visible:after:outline-2 focus-visible:after:-outline-offset-2"
        :class="task.status === 'cancelled' && 'line-through'"
        @click.left.exact.prevent="emit('open', task)"
        >{{ task.title }}</a
      >
    </NuxtLink>
    <CardModelLabel :task="task" :setting="board.models.setting.value" class="mb-2" />
    <p v-if="$slots.metadata" class="mb-2 text-xs wrap-anywhere text-muted empty:hidden">
      <slot name="metadata" />
    </p>
    <p
      v-if="hold"
      class="mb-3 text-sm wrap-anywhere"
      :class="attention ? 'text-error' : 'text-muted'"
    >
      <UIcon
        v-if="attention"
        name="i-lucide-hand"
        class="mr-1 inline-block size-4 align-text-bottom"
      />{{ hold }}
    </p>
    <p v-if="progress" class="mb-3 text-sm text-muted tabular-nums">{{ progress }}</p>
    <p v-if="reason" :id="reasonId" class="mb-2 text-sm wrap-anywhere text-error">{{ reason }}</p>
    <div class="flex items-center gap-2 text-xs text-muted">
      <FaceMark size="xs" :name="markName(task.assignee, board.agentName, session.person)" />
      <span class="min-w-0 truncate">{{
        assigneeName(task.assignee, session.person?.id, board.personal)
      }}</span>
      <span class="ml-auto shrink-0 tabular-nums">
        {{ t('boards.commentsCount', { n: numberText(task.comment_count) }, task.comment_count) }}
      </span>
      <span v-if="task.revision" class="shrink-0 tabular-nums">{{
        t('boards.attempt', { n: numberText(task.revision) })
      }}</span>
    </div>
  </UCard>
</template>
