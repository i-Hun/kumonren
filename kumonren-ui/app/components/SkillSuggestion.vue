<script setup lang="ts">
/** A skill that the agent offers. Nothing is written without a press. */
import { useUnattended } from '~/composables/useUnattended'
import { t } from '~/utils/i18n'
import type { Offered, Standing } from '~/utils/keepSkill'

const { suggestion, team = null } = defineProps<{
  suggestion: { name: string; description: string; skill_md: string }
  /** The team of the conversation, if it is with the agent of one. */
  team?: string | null
}>()

const api = useHub()
const session = useSessionStore()
const unattended = useUnattended()
const heading = useId()
/** What is under the fields of SKILL.md; its name and description stand above. */
const instructions = computed(() =>
  suggestion.skill_md.slice(suggestion.skill_md.indexOf('\n---\n') + 5),
)

const places = computed(() => {
  const at = { name: suggestion.name, text: suggestion.skill_md }
  const own = {
    ...at,
    scope: `personal/${session.person?.id}`,
    publish: true,
    button: t('library.keepMine'),
    kept: t('library.kept'),
  }
  if (!team) return [own]
  const theirs = {
    ...at,
    scope: `team/${team}`,
    publish: false,
    button: t('library.reviewTeam', { team }),
    kept: t('library.sentTeam', { team }),
  }
  return [own, theirs]
})

const standing = ref<Record<string, Standing>>({})
const busy = ref(false)

async function keep(place: Offered) {
  busy.value = true
  standing.value[place.scope] = await keepSkill(api, place)
  busy.value = false
}

useWhenSignedIn(async () => {
  for (const place of places.value) {
    const found = await skillStanding(api, place, unattended)
    // Whoever may not write in the team may not read its history: a press will say so.
    if (found.ok) standing.value[place.scope] = found
  }
})

function stateOf(scope: string) {
  const found = standing.value[scope]
  return { kept: found?.ok && found.state === 'kept', problem: found?.ok ? '' : found?.problem }
}
</script>

<template>
  <section
    class="grid gap-3 rounded-xl border border-default px-4 py-3.5"
    :aria-labelledby="heading"
  >
    <h2 :id="heading" class="flex gap-2.5 text-lg font-semibold text-highlighted">
      <UIcon name="i-lucide-lightbulb" class="mt-0.5 size-5 shrink-0" />
      <span class="min-w-0 wrap-anywhere">{{
        t('library.suggestedSkill', { name: suggestion.name })
      }}</span>
    </h2>
    <p class="max-w-prose wrap-anywhere">{{ suggestion.description }}</p>
    <details>
      <summary class="cursor-pointer text-sm text-muted">{{ t('library.instructions') }}</summary>
      <pre
        class="mt-2 max-h-64 overflow-auto text-sm wrap-anywhere whitespace-pre-wrap"
        tabindex="0"
        v-text="instructions"
      />
    </details>
    <template v-for="place in places" :key="place.scope">
      <p v-if="stateOf(place.scope).kept" role="status">
        {{ place.kept }}
        <ULink :to="skillPage(place.scope, place.name)">{{ t('library.openSkill') }}</ULink>
      </p>
      <template v-else>
        <ErrorNote v-if="stateOf(place.scope).problem" :text="stateOf(place.scope).problem!" />
        <div>
          <UButton
            :color="place.publish ? 'primary' : 'neutral'"
            :variant="place.publish ? 'solid' : 'outline'"
            class="wrap-anywhere"
            :disabled="busy"
            @click="keep(place)"
          >
            {{ place.button }}
          </UButton>
        </div>
      </template>
    </template>
  </section>
</template>
