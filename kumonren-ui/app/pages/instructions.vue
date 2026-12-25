<script setup lang="ts">
import type { paths } from '~/types/api'
import { useSessionStore } from '~/stores/session'

type Instructions =
  paths['/api/v1/instructions']['get']['responses'][200]['content']['application/json']

const api = useHub()
const session = useSessionStore()
const read = ref<Instructions>()
const draft = ref('')
const problem = ref('')
const saved = ref(false)
/** Somebody saved another text after the one in the box was read. */
const overtaken = ref(false)
const busy = ref(false)
/** Whose text is in the box: another person who signs in gets their own. */
let owner: string | undefined

// Characters as the hub counts them, not the units of JavaScript.
const length = computed(() => [...draft.value.trim()].length)
const long = computed(() => read.value !== undefined && length.value > read.value.max_characters)
const changed = computed(() => read.value !== undefined && draft.value.trim() !== read.value.text)

async function load() {
  const answer = await outcome(api.GET('/api/v1/instructions'))
  if (!answer.ok) {
    problem.value = problemText(answer)
    return
  }
  const person = session.person?.id
  const typed = person === owner && changed.value
  owner = person
  read.value = answer.data
  if (!typed) draft.value = answer.data.text
}

async function save() {
  if (!read.value) return
  busy.value = true
  problem.value = ''
  saved.value = false
  overtaken.value = false
  const body = { text: draft.value, seen: read.value.version }
  const done = await outcome(api.PUT('/api/v1/instructions', { body }))
  if (done.ok) saved.value = true
  else if (done.status === 409) overtaken.value = true
  else problem.value = problemText(done)
  await load()
  busy.value = false
}

function take(text: string) {
  draft.value = text
  saved.value = false
}

useWhenSignedIn(() => {
  problem.value = ''
  saved.value = false
  overtaken.value = false
  return load()
})
</script>

<template>
  <ScrollPage title="Your instructions">
    <p class="max-w-prose text-muted">
      Say once how your agent is to work with you: tone, language, habits. It follows this from your
      next message in your own conversations. Agents of teams do not get it. It gives the agent no
      right and switches off no question to you.
    </p>
    <form v-if="read" class="space-y-3" @submit.prevent="save">
      <UTextarea
        v-model="draft"
        aria-label="Instructions for your agent"
        placeholder="Answer in French. Keep it short."
        :rows="10"
        class="w-full"
        @update:model-value="saved = false"
      />
      <div class="flex flex-wrap items-center gap-3">
        <UButton type="submit" :loading="busy" :disabled="!changed || long">Save</UButton>
        <span class="text-sm" :class="long ? 'text-error' : 'text-muted'">
          {{ length }} of {{ read.max_characters }} characters
        </span>
        <span v-if="saved && !changed" role="status" class="text-sm text-muted">Saved.</span>
      </div>
    </form>
    <PageSection v-if="read && overtaken" title="The text in use now">
      <p role="alert" class="max-w-prose">
        It was changed elsewhere meanwhile, so yours is not saved. Look, then save again.
      </p>
      <p class="rounded-lg border border-default p-3 wrap-anywhere whitespace-pre-wrap">
        {{ read.text || 'No instructions.' }}
      </p>
    </PageSection>
    <ErrorNote v-if="problem" :text="problem" />
    <PageSection v-if="read?.earlier.length" title="Earlier versions">
      <ol class="space-y-3">
        <li
          v-for="one in read.earlier"
          :key="one.version"
          class="space-y-2 rounded-lg border border-default p-3"
        >
          <p class="text-sm text-muted">
            Version {{ one.version }}, {{ dateTime(one.written_at) }}
          </p>
          <p class="max-h-40 overflow-y-auto wrap-anywhere whitespace-pre-wrap" tabindex="0">
            {{ one.text || 'No instructions.' }}
          </p>
          <UButton
            v-if="one.text"
            color="neutral"
            variant="outline"
            size="sm"
            :aria-label="`Use the text of version ${one.version}`"
            @click="take(one.text)"
          >
            Use this text
          </UButton>
        </li>
      </ol>
    </PageSection>
  </ScrollPage>
</template>
