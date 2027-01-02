<script setup lang="ts">
import { t, numberText } from '~/utils/i18n'
const props = defineProps<{
  board: BoardAdapter
  /** The cards that the page shows. Only these can be acted on. */
  tasks: BoardCard[]
  /** Whether the view offers a selection. */
  shown: boolean
}>()
const emit = defineEmits<{
  answered: []
  height: [pixels: number]
  /** The bar went away while it held the focus. */
  left: []
}>()

const session = useSessionStore()
const keys = retryKeys()
const selection = useBoardSelection()!
const { busy, picked } = selection
const chosen = ref<string>()
const note = ref('')
const open = computed(() => props.shown && !!picked.value.length)
const refusedCount = computed(() => picked.value.filter((task) => selection.reason(task.id)).length)
const bar = useTemplateRef('bar')
watch(
  bar,
  (element, _, onCleanup) => {
    if (!element) return emit('height', 0)
    const size = new ResizeObserver(() => emit('height', element.offsetHeight))
    size.observe(element)
    onCleanup(() => size.disconnect())
  },
  { flush: 'post' },
)

const lanes = computed(() =>
  (Object.keys(laneTitles) as Lane[]).filter((lane) => props.board.personal || lane !== 'draft'),
)
const choices = computed(() => [
  ...lanes.value
    .filter((lane) => lane !== 'cancelled')
    .map((lane) => ({
      value: `move:${lane}`,
      label: t('boardTools.moveTo', { column: laneTitles[lane] }),
    })),
  ...[
    ...taskAssignees(props.board.personal, session.person?.id ?? ''),
    ...props.board.people.colleagues.value,
  ]
    .filter((item) => !props.board.personal || item.value !== 'draft')
    .map((item) => ({
      value: `assign:${item.value}`,
      label: t('boardTools.assignTo', { name: item.label }),
    })),
  { value: 'cancel', label: t('boardTools.cancelCards') },
])

const available = computed(() => choices.value.some((item) => item.value === chosen.value))
watchEffect(() => {
  if (chosen.value && !available.value) chosen.value = undefined
})

const holdsFocus = () => !!bar.value?.contains(document.activeElement)

/** The focus of the keyboard stays with the bar, or on the board when the bar goes. */
async function keepFocus(held: boolean) {
  if (!held) return
  await nextTick()
  const at = document.activeElement
  if (at && at !== document.body && at.isConnected) return
  if (open.value) bar.value?.querySelector<HTMLElement>('[type="submit"]')?.focus()
  else emit('left')
}

function selectAll() {
  for (const task of props.tasks) selection.toggle(task.id, true)
}

function clear() {
  const held = holdsFocus()
  selection.clear()
  note.value = ''
  chosen.value = undefined
  void keepFocus(held)
}

/** The request of the chosen action for one card, `null` if the card already is
 * where it should be, or why the board has no such action for it. */
function requestFor(task: BoardCard, choice: string): ActionRequest | (() => string) | null {
  const [kind, target = ''] = choice.split(':')
  if (kind === 'cancel') return { action: 'cancel', revision: task.revision }
  if (kind === 'assign') {
    const assignee = !props.board.personal && target === 'nobody' ? null : target
    const model = props.board.personal && target === agent && task.model
    return { action: 'assign', assignee, assignment: task.assignment, ...(model && { model }) }
  }
  const from = laneOf(task, props.board.personal)
  const lane = target as Lane
  if (from === lane) return null
  const me = session.person?.id ?? ''
  const action = laneMoves(task, me, props.board.personal)[lane]
  if (!action)
    return () => t('boardTools.cannotMove', { from: laneTitles[from], to: laneTitles[lane] })
  if (action === 'finish' && !note.value.trim()) return () => t('boardTools.resultNeeded')
  return laneRequest(task, action, note.value.trim(), me)
}

async function apply() {
  const choice = chosen.value
  if (busy.value || !choice || !available.value) return
  // Asked before the button is disabled, which takes the focus from it.
  const held = holdsFocus()
  busy.value = true
  selection.forgetReasons()
  // One after another, each through the action of the single card.
  for (const task of [...picked.value]) {
    if (choice !== chosen.value || !available.value) break
    const request = requestFor(task, choice)
    let reason = typeof request === 'function' ? request : undefined
    if (request && typeof request !== 'function') {
      const press = { id: task.id, request }
      const read = await props.board.act(task.id, request, keys.of(press))
      keys.answered(press, read.ok ? 200 : read.status)
      if (!read.ok) {
        const text = shallowRef<() => string>()
        await showTaskRefusal(read, props.board.models, text)
        reason = text.value
      }
    }
    if (reason) selection.refuse(task.id, reason)
    else selection.toggle(task.id, false)
  }
  note.value = ''
  busy.value = false
  emit('answered')
  await keepFocus(held)
}
</script>

<template>
  <section
    v-if="open"
    ref="bar"
    class="absolute inset-x-2 bottom-2 z-20 max-h-2/3 overflow-y-auto rounded-xl bg-elevated p-2 ring ring-accented md:inset-x-6 [@media(max-height:500px)]:flex [@media(max-height:500px)]:items-center [@media(max-height:500px)]:gap-2 [@media(max-height:500px)]:overflow-x-auto [@media(max-height:500px)]:*:mt-0 [@media(max-height:500px)]:*:shrink-0 [@media(max-height:500px)]:*:whitespace-nowrap"
    :aria-label="t('boardTools.bulkActions')"
  >
    <form
      class="flex flex-wrap items-center gap-2 [@media(max-height:500px)]:flex-nowrap [@media(max-height:500px)]:*:shrink-0"
      @submit.prevent="apply"
    >
      <span class="px-1 text-sm font-semibold text-highlighted tabular-nums">{{
        t('boardTools.selectedCount', { n: numberText(picked.length) }, picked.length)
      }}</span>
      <UButton color="neutral" variant="outline" :disabled="busy" @click="selectAll">{{
        t('boardTools.selectAll')
      }}</UButton>
      <USelect
        v-model="chosen"
        :disabled="busy"
        :items="choices"
        :placeholder="t('boardTools.chooseAction')"
        :aria-label="t('boardTools.selectedAction')"
        class="w-56 max-w-full"
      />
      <UInput
        v-if="chosen?.startsWith('move:')"
        v-model="note"
        class="min-w-40 flex-1"
        :aria-label="t('boardTools.resultOrNote')"
        :placeholder="t('boardTools.resultOrNote')"
      />
      <UButton type="submit" :loading="busy" :disabled="!available">{{
        t('boardTools.apply')
      }}</UButton>
      <UButton color="neutral" variant="outline" :disabled="busy" @click="clear">{{
        t('boardTools.clearSelection')
      }}</UButton>
    </form>
    <p
      v-if="chosen === 'move:running' || (board.personal && chosen === `assign:${agent}`)"
      class="mt-1 px-1 text-sm text-muted"
    >
      {{ t('boardTools.usesBudget') }}
    </p>
    <!-- There before it speaks, so that a screen reader hears the change. -->
    <p aria-live="polite" class="mt-1 px-1 text-sm text-error empty:sr-only">
      {{
        refusedCount
          ? t('boardTools.refusedCount', { n: numberText(refusedCount) }, refusedCount)
          : ''
      }}
    </p>
  </section>
</template>
