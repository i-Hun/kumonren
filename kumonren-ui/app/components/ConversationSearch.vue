<script setup lang="ts">
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import { problemText, type Failure } from '~/utils/outcome'

type Match = components['schemas']['SessionMatch']

const { disabled } = defineProps<{ disabled?: boolean }>()
const conversations = useConversationsStore()
const field = useTemplateRef('field')
const words = ref('')
const matches = shallowRef<Match[]>()
const reading = shallowRef<AbortController>()
const problem = shallowRef<Failure>()

function reset() {
  reading.value?.abort()
  reading.value = undefined
  matches.value = undefined
  problem.value = undefined
}

watch([words, () => disabled], reset)
onBeforeUnmount(reset)

async function search() {
  const query = words.value.trim()
  if (!query || reading.value) return
  // On a phone the list is below the other pages in a scrolling menu.
  field.value?.inputRef?.scrollIntoView({ block: 'center' })
  const request = new AbortController()
  reading.value = request
  problem.value = undefined
  matches.value = undefined
  const found = await outcome(
    useHub().POST('/api/v1/session-search', { body: { query }, signal: request.signal }),
  )
  if (request.signal.aborted) return
  reading.value = undefined
  if (found.ok) matches.value = found.data.matches
  else problem.value = found
}

function clear() {
  words.value = ''
  field.value?.inputRef?.focus()
}
</script>

<template>
  <slot v-if="disabled" />
  <form
    v-else
    role="search"
    :data-searching="words.trim() ? '' : undefined"
    class="flex shrink-0 items-center gap-1 border-b border-default px-3 py-2"
    @submit.prevent="search"
  >
    <UInput
      ref="field"
      v-model="words"
      :aria-label="t('chat.searchConversations')"
      :placeholder="t('chat.searchConversations')"
      autocomplete="off"
      enterkeyhint="search"
      :spellcheck="false"
      class="min-w-0 flex-1"
    />
    <UButton
      v-if="words"
      icon="i-lucide-x"
      :aria-label="t('chat.clearSearch')"
      color="neutral"
      variant="ghost"
      @click="clear"
    />
    <UButton
      type="submit"
      icon="i-lucide-search"
      :aria-label="t('chat.search')"
      color="neutral"
      variant="outline"
      :disabled="!words.trim()"
      :loading="!!reading"
    />
  </form>
  <div v-if="!disabled" class="min-h-0 overflow-y-auto">
    <p v-if="reading" role="status" class="px-4 py-3 text-muted">{{ t('chat.loading') }}</p>
    <ErrorNote
      v-else-if="problem"
      :text="problem.code === 'invalid_query' ? t('chat.invalidQuery') : problemText(problem)"
      class="m-3"
    />
    <template v-else-if="matches">
      <p v-if="!matches.length" role="status" class="px-4 py-3 text-muted">
        {{ t('chat.noMatches') }}
      </p>
      <ul v-else :aria-label="t('chat.matches')">
        <li v-for="match in matches" :key="match.link" class="border-b border-default">
          <TurnLink
            :link="match.link"
            raw
            class="relative grid gap-1 px-4 py-2 text-sm -outline-offset-2 hover:bg-elevated"
            active-class="bg-selected before:absolute before:inset-y-0 before:left-0 before:w-0.75 before:bg-lead"
          >
            <span class="truncate font-medium text-highlighted">{{
              conversations.titleOf(match) ?? match.name
            }}</span>
            <span class="wrap-anywhere">{{ match.snippet }}</span>
            <span class="wrap-anywhere text-muted">
              {{ match.source === 'question' ? t('chat.question') : t('chat.reply') }} ·
              {{ match.team ? t('chat.team', { team: match.team }) : t('chat.personalAgent') }}
            </span>
          </TurnLink>
        </li>
      </ul>
    </template>
    <slot v-else />
  </div>
</template>
