<script setup lang="ts">
import { t } from '~/utils/i18n'
import { taskStatus } from '~/utils/board'
const props = defineProps<{ tasks: BoardCard[]; personal: boolean }>()
const route = useRoute()
const session = useSessionStore()
const filter = computed(() => filterOf(route.query))

// USelect takes no empty value.
const any = 'any'
function set(part: Partial<BoardFilter>) {
  const query = Object.fromEntries(
    Object.entries({ ...route.query, ...part }).filter(
      // The placeholder is of the two selects. Typed words may read the same.
      ([key, value]) => value && !(value === any && (key === 'assignee' || key === 'state')),
    ),
  )
  return navigateTo({ path: route.path, query, hash: route.hash }, { replace: true })
}
const clear = () => set({ q: '', assignee: '', state: '' })

// The field keeps what is typed while the address still catches up.
const words = ref(filter.value.q)
watch(
  () => filter.value.q,
  (q) => (words.value = q),
)
function search(value: string | number) {
  words.value = String(value)
  return set({ q: words.value })
}

const assignees = computed(() => {
  const seen = new Set(props.tasks.map((task) => task.assignee ?? nobody))
  if (filter.value.assignee) seen.add(filter.value.assignee)
  return [
    { value: any, label: t('boardTools.anyAssignee') },
    ...[...seen].map((value) => ({
      value,
      label: assigneeName(value === nobody ? null : value, session.person?.id, props.personal),
    })),
  ]
})
const states = computed(() => [
  { value: any, label: t('boardTools.anyState') },
  ...statuses.map((value) => ({ value, label: taskStatus(value) })),
])
</script>

<template>
  <div class="flex flex-wrap items-center gap-2 py-1" role="search">
    <UInput
      :model-value="words"
      icon="i-lucide-search"
      :placeholder="t('boardTools.searchCards')"
      :aria-label="t('boardTools.searchCards')"
      @update:model-value="search"
    />
    <USelect
      :model-value="filter.assignee || any"
      :items="assignees"
      :aria-label="t('boardTools.filterAssignee')"
      class="w-40"
      @update:model-value="set({ assignee: $event })"
    />
    <USelect
      :model-value="filter.state || any"
      :items="states"
      :aria-label="t('boardTools.filterState')"
      class="w-36"
      @update:model-value="set({ state: $event as BoardFilter['state'] })"
    />
    <UButton v-if="isFiltering(filter)" color="neutral" variant="ghost" @click="clear">{{
      t('boardTools.clearFilters')
    }}</UButton>
  </div>
</template>
