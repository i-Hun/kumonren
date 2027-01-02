<script setup lang="ts">
import { t } from '~/utils/i18n'

const { board, me } = defineProps<{
  board: BoardAdapter
  /** How the value names the reader. */
  me: string
}>()
/** One of `taskAssignees`, or the id of a colleague. */
const assignee = defineModel<string>({ required: true })

const { colleagues, problem, nameOf } = board.people
const fixed = computed(() => taskAssignees(board.personal, me))
/** Of a radio button, so an id is the choice of a colleague. */
const kind = computed({
  get: () =>
    !assignee.value || fixed.value.some((item) => item.value === assignee.value)
      ? assignee.value
      : colleague,
  set: (chosen) => (assignee.value = chosen),
})
const kinds = computed(() =>
  colleagues.value.length || kind.value === colleague
    ? [...fixed.value, { value: colleague, label: t('boards.colleagueOption') }]
    : fixed.value,
)
const person = computed({
  get: () => (assignee.value === colleague ? undefined : assignee.value),
  set: (id) => (assignee.value = id ?? colleague),
})
/** Somebody who has the card and left the team keeps their name. */
const people = computed(() => {
  const now = person.value
  return !now || colleagues.value.some((one) => one.value === now)
    ? colleagues.value
    : [...colleagues.value, { value: now, label: nameOf(now), disabled: true }]
})
</script>

<template>
  <div class="min-w-0 space-y-2">
    <URadioGroup
      v-model="kind"
      :legend="t('boards.assignee')"
      orientation="horizontal"
      :items="kinds"
      :ui="{ fieldset: 'min-h-8 flex-wrap items-center', label: 'wrap-anywhere' }"
    />
    <USelectMenu
      v-if="kind === colleague"
      v-model="person"
      value-key="value"
      :items="people"
      :placeholder="t('boards.chooseColleague')"
      :aria-label="t('boards.colleagueOption')"
      class="w-64 max-w-full"
    />
    <ErrorNote v-if="problem" :text="problem" />
  </div>
</template>
