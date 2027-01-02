<script setup lang="ts">
import { pathOf } from '~/utils/conversationApi'
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { paths } from '~/types/api'

type SkillHistory =
  paths['/api/v1/skills/{name}/history']['get']['responses'][200]['content']['application/json']

/** Who changed what and when, and for an agent the way to retire it. */
const props = defineProps<{
  scope: string
  name: string
  history: SkillHistory
  retirable: boolean
  moving: boolean
}>()
const emit = defineEmits<{
  changed: []
  putInUse: [version: number]
  archiveCreation: [
    version: number,
    seen: { resource_id: string; moves: number; archive_revision: number },
  ]
}>()

const api = useHub()
const busy = ref(false)
const problem = shallowRef<Failure>()

const names = computed(() => new Map(props.history.people.map((one) => [one.id, one.name])))
const called = (id: string) => names.value.get(id) ?? t('library.formerUser')

const lines = computed(() => {
  const published = props.history.versions
    .filter((one) => one.state === 'published')
    .map((one) => ({
      change: null,
      at: one.changed_at,
      text: t('library.changePublished', {
        person: called(one.changed_by),
        version: numberText(one.version),
      }),
    }))
  const released = props.history.releases.map((one) => ({
    change: null,
    at: one.moved_at,
    text: t('library.changeReleased', {
      person: called(one.moved_by),
      version: numberText(one.version),
    }),
  }))
  const retirements = props.history.retirements.map((one) => ({
    change: null,
    at: one.changed_at,
    text: one.retired
      ? t('library.changeRetired', { person: called(one.actor) })
      : t('library.changeRestored', { person: called(one.actor) }),
  }))
  const agentChanges = (props.history.agent_changes ?? []).map((change) => ({
    change,
    at: change.changed_at,
    text:
      change.before === null
        ? t('library.changeAgentFirst', { after: numberText(change.after) })
        : t('library.changeAgent', {
            before: numberText(change.before),
            after: numberText(change.after),
          }),
  }))
  return [...published, ...released, ...retirements, ...agentChanges].sort(
    (a, b) => Date.parse(b.at) - Date.parse(a.at),
  )
})

async function decide() {
  busy.value = true
  problem.value = undefined
  const done = await outcome(
    api.PUT('/api/v1/skills/{name}/retired', {
      params: { path: { name: props.name }, query: { scope: props.scope } },
      body: {
        retired: !props.history.retired,
        revision: props.history.retirements[0]?.revision ?? 0,
      },
    }),
  )
  if (!done.ok) problem.value = done
  emit('changed')
  busy.value = false
}
</script>

<template>
  <PageSection :title="t('library.changeHistory')">
    <p v-if="history.retired" class="max-w-prose">{{ t('library.retiredHint') }}</p>
    <UButton
      v-if="retirable && history.may_publish"
      color="neutral"
      variant="outline"
      :loading="busy"
      @click="decide"
    >
      {{ history.retired ? t('library.restore') : t('library.retire') }}
    </UButton>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <ul v-if="lines.length" class="divide-y divide-default border-y border-default text-sm">
      <li v-for="(line, index) in lines" :key="index" class="flex flex-wrap gap-2 py-2">
        <div class="mr-auto min-w-0 wrap-anywhere">
          <p>{{ line.text }}</p>
          <div v-if="line.change" class="flex flex-wrap gap-x-2 text-xs text-muted">
            <ULink
              v-if="line.change.conversation_name"
              :to="pathOf({ team: null, name: line.change.conversation_name })"
              class="underline"
            >
              {{ line.change.conversation_name }}
            </ULink>
            <span v-else>{{ t('library.changeConversationUnavailable') }}</span>
            <span v-if="line.change.outside">{{ t('library.changeOutside') }}</span>
          </div>
        </div>
        <time class="text-muted" :datetime="line.at">{{ dateTime(line.at) }}</time>
        <UButton
          v-if="
            line.change &&
            line.change.before !== null &&
            line.change.before !== history.in_use &&
            history.may_publish &&
            typeof history.resource_id === 'string'
          "
          size="xs"
          color="neutral"
          variant="outline"
          :loading="moving"
          @click="emit('putInUse', line.change.before)"
        >
          {{ t('library.restoreVersion', { version: numberText(line.change.before) }) }}
        </UButton>
        <UButton
          v-else-if="
            line.change?.before === null &&
            line.change.can_archive === true &&
            history.may_publish &&
            typeof history.resource_id === 'string' &&
            typeof history.archive_revision === 'number'
          "
          type="button"
          size="xs"
          color="neutral"
          variant="outline"
          :loading="moving"
          @click="
            emit('archiveCreation', line.change.after, {
              resource_id: history.resource_id,
              moves: history.moves,
              archive_revision: history.archive_revision,
            })
          "
        >
          {{ t('library.archiveCreation') }}
        </UButton>
      </li>
    </ul>
  </PageSection>
</template>
