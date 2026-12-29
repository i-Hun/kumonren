<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { paths } from '~/types/api'
import { useSessionStore } from '~/stores/session'

type Instructions =
  paths['/api/v1/instructions']['get']['responses'][200]['content']['application/json']

const api = useHub()
const session = useSessionStore()
const read = ref<Instructions>()
const draft = ref('')
const problem = shallowRef<Failure>()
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
    problem.value = answer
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
  problem.value = undefined
  saved.value = false
  overtaken.value = false
  const body = { text: draft.value, seen: read.value.version }
  const done = await outcome(api.PUT('/api/v1/instructions', { body }))
  if (done.ok) saved.value = true
  else if (done.status === 409) overtaken.value = true
  else problem.value = done
  await load()
  busy.value = false
}

function take(text: string) {
  draft.value = text
  saved.value = false
}

useWhenSignedIn(() => {
  problem.value = undefined
  saved.value = false
  overtaken.value = false
  return load()
})
</script>

<template>
  <ScrollPage :title="t('library.yourInstructions')">
    <p class="max-w-prose text-muted">
      {{ t('library.instructionsHelp') }}
    </p>
    <form v-if="read" class="space-y-3" @submit.prevent="save">
      <UTextarea
        v-model="draft"
        :aria-label="t('library.agentInstructions')"
        :placeholder="t('library.instructionsExample')"
        :rows="10"
        class="w-full"
        @update:model-value="saved = false"
      />
      <div class="flex flex-wrap items-center gap-3">
        <UButton type="submit" :loading="busy" :disabled="!changed || long">{{
          t('library.save')
        }}</UButton>
        <span class="text-sm" :class="long ? 'text-error' : 'text-muted'">
          {{
            t('library.characters', {
              length: numberText(length, { useGrouping: false }),
              limit: numberText(read.max_characters, { useGrouping: false }),
            })
          }}
        </span>
        <span v-if="saved && !changed" role="status" class="text-sm text-muted">{{
          t('library.saved')
        }}</span>
      </div>
    </form>
    <PageSection v-if="read && overtaken" :title="t('library.currentText')">
      <p role="alert" class="max-w-prose">
        {{ t('library.instructionsConflict') }}
      </p>
      <p class="rounded-lg border border-default p-3 wrap-anywhere whitespace-pre-wrap">
        {{ read.text || t('library.noInstructions') }}
      </p>
    </PageSection>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <PageSection v-if="read?.earlier.length" :title="t('library.earlierVersions')">
      <ol class="space-y-3">
        <li
          v-for="one in read.earlier"
          :key="one.version"
          class="space-y-2 rounded-lg border border-default p-3"
        >
          <p class="text-sm text-muted">
            {{
              t('library.versionDate', {
                version: numberText(one.version),
                when: dateTime(one.written_at),
              })
            }}
          </p>
          <p class="max-h-40 overflow-y-auto wrap-anywhere whitespace-pre-wrap" tabindex="0">
            {{ one.text || t('library.noInstructions') }}
          </p>
          <UButton
            v-if="one.text"
            color="neutral"
            variant="outline"
            size="sm"
            :aria-label="t('library.useVersion', { version: numberText(one.version) })"
            @click="take(one.text)"
          >
            {{ t('library.useText') }}
          </UButton>
        </li>
      </ol>
    </PageSection>
  </ScrollPage>
</template>
