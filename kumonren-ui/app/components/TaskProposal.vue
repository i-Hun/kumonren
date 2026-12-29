<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'
import type { ProposedCard } from '~/composables/useTeamBoard'

const props = defineProps<{
  board: BoardAdapter
  task: components['schemas']['BoardTaskWithBody']
}>()
const emit = defineEmits<{ answered: [] }>()

const keys = retryKeys()
const proposed = shallowRef<ProposedCard[]>([])
const problem = shallowRef<() => string>()
const busy = ref(false)
/** The cards of a split that exist, so that a retry makes none of them twice. */
const made = new Map<string, string>()

async function ask() {
  busy.value = true
  problem.value = undefined
  const press = { task: props.task.id, title: props.task.title, body: props.task.body }
  const done = await props.board.propose(props.task.id, keys.of(press))
  keys.answered(press, done.ok ? 200 : done.status)
  if (done.ok) proposed.value = done.data.cards
  else await showTaskRefusal(done, props.board.models, problem)
  busy.value = false
}

/** A clearer text replaces this one; a split becomes drafts that this card
 * waits for, so nothing starts until a person assigns them. */
async function apply() {
  const [first, ...rest] = proposed.value
  if (!first) return
  const { id, model } = props.task
  if (!rest.length) {
    const edit = { title: first.title, body: first.body }
    return props.board.act(id, { edit }, keys.of({ id, edit }))
  }
  const parts: string[] = []
  for (const { title, body } of proposed.value) {
    const press = JSON.stringify([id, title, body])
    let part = made.get(press)
    if (!part) {
      const card = {
        title,
        body,
        assignee: props.board.personal ? 'draft' : null,
        priority: props.task.priority,
        ...(model && { model }),
      }
      const done = await props.board.create(card, keys.of({ id, card }))
      if (!done.ok) return done
      part = (done.data as { task: { id: string } }).task.id
      made.set(press, part)
    }
    parts.push(part)
  }
  const link = { action: 'link' as const, waits_for: parts }
  const linked = await props.board.act(id, link, keys.of({ id, link }))
  if (!linked.ok) keys.answered({ id, link }, linked.status)
  return linked
}

async function accept() {
  busy.value = true
  problem.value = undefined
  const done = await apply()
  // A kept proposal can be accepted again: the same keys make nothing twice.
  if (done?.ok) {
    proposed.value = []
    // The same words accepted later are a new change.
    keys.clear()
    made.clear()
  } else if (done) problem.value = () => problemText(done)
  busy.value = false
  emit('answered')
}
</script>

<template>
  <div class="space-y-3">
    <UButton
      v-if="!proposed.length"
      color="neutral"
      variant="outline"
      icon="i-lucide-sparkles"
      :loading="busy"
      @click="ask"
    >
      {{ t('boardTools.suggest') }}
    </UButton>
    <AskingPanel
      v-else
      icon="i-lucide-sparkles"
      :title="
        proposed.length > 1
          ? t('boardTools.split', { n: proposed.length }, proposed.length)
          : t('boardTools.clearerText')
      "
    >
      <ol class="space-y-2">
        <li v-for="(card, at) in proposed" :key="at">
          <p class="font-semibold wrap-anywhere">{{ card.title }}</p>
          <p class="wrap-anywhere whitespace-pre-wrap">{{ card.body }}</p>
        </li>
      </ol>
      <p class="text-sm text-muted">{{ t('boardTools.unchanged') }}</p>
      <div class="flex flex-wrap gap-2">
        <UButton :loading="busy" @click="accept">{{ t('boardTools.accept') }}</UButton>
        <UButton color="neutral" variant="outline" :disabled="busy" @click="proposed = []">
          {{ t('boardTools.discard') }}
        </UButton>
      </div>
    </AskingPanel>
    <ErrorNote v-if="problem" :text="problem()" />
  </div>
</template>
