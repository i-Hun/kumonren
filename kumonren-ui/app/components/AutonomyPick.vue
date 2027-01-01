<script setup lang="ts">
import { useUnattended } from '~/composables/useUnattended'
import { t } from '~/utils/i18n'
import { modes as levels, type AutonomySettings, type ConversationMode } from '~/utils/autonomy'

/** How much the agent decides in one stored personal conversation. */
const { name, turn = undefined } = defineProps<{
  name: string
  /** The state of the turn that goes on: words in it may set the mode. */
  turn?: string
}>()

const api = useHub()
const toast = useToast()
const unattended = useUnattended()
const path = computed(() => ({ params: { path: { name } } }))
const settings = shallowRef<AutonomySettings>()
/** `null`: as in the settings; `undefined`: not read yet. */
const chosen = ref<ConversationMode>()
/** The modes that have an effect here, as the hub says. */
const choices = shallowRef<string[]>([])
/** The run of a card: the conversation that made it decides. */
const inCard = computed(() => !choices.value.includes('limited'))
const failed = ref(false)

async function load(headers: Record<string, string> = {}) {
  const [mine, here] = await Promise.all([
    outcome(api.GET('/api/v1/autonomy', { headers })),
    outcome(api.GET('/api/v1/sessions/{name}/autonomy', { ...path.value, headers })),
  ])
  failed.value = !mine.ok || !here.ok
  settings.value = mine.ok ? mine.data : undefined
  chosen.value = here.ok ? here.data.mode : undefined
  choices.value = here.ok ? here.data.choices : []
}

async function choose(mode: ConversationMode) {
  const done = await outcome(
    api.PUT('/api/v1/sessions/{name}/autonomy', { ...path.value, body: { mode } }),
  )
  if (!done.ok) {
    toast.add({
      title: t('autonomy.notChanged'),
      description: problemText(done),
      color: 'error',
      icon: 'i-lucide-circle-alert',
    })
  }
  await load()
}

/** The changes of the person hold here only in the mode that they chose. */
function words(mode: ConversationMode, mine: AutonomySettings): string {
  const effective = mode ?? mine.mode
  return modeWithChanges(effective, effective === mine.mode ? mine.changes : 0)
}

const label = computed(() => {
  const mine = settings.value
  if (!mine || chosen.value === undefined || choices.value.length === 0) return
  if (!inCard.value) return words(chosen.value, mine)
  return chosen.value === 'ask' ? t('autonomy.askAll') : t('autonomy.asCard')
})
const items = computed(() => {
  const mine = settings.value
  if (!mine) return []
  const one = (mode: ConversationMode, title: string, description: string) => ({
    label: title,
    description,
    type: 'checkbox' as const,
    // A mode without effect, stored before, leaves the card as it was made.
    checked: inCard.value ? (chosen.value === 'ask') === (mode === 'ask') : chosen.value === mode,
    onUpdateChecked: () => void choose(mode),
  })
  const askAll = one('ask', t('autonomy.askAll'), t('autonomy.askAllShort'))
  const modes = inCard.value
    ? [one(null, t('autonomy.asCard'), t('autonomy.asCardShort')), askAll]
    : [
        one(null, t('autonomy.asSettings'), words(null, mine)),
        ...levels.map((mode) => one(mode, modeName(mode), t(`autonomy.${mode}Short`))),
        // Only words in a conversation set this one; it is shown while it holds.
        ...(chosen.value === 'ask' ? [askAll] : []),
      ]
  const where = inCard.value ? t('autonomy.cardDecides') : t('autonomy.onlyHere')
  return [
    [{ label: where, type: 'label' as const }, ...modes],
    [
      {
        label: t('autonomy.fineTuning'),
        description: t('autonomy.fineTuningShort'),
        to: '/autonomy',
      },
    ],
  ]
})

useWhenSignedIn(() => load(unattended()))
watch(
  () => turn,
  () => load(unattended()),
)
</script>

<template>
  <UButton
    v-if="failed"
    color="error"
    variant="ghost"
    icon="i-lucide-rotate-cw"
    :label="t('autonomy.notRead')"
    @click="load()"
  />
  <UDropdownMenu
    v-else-if="label"
    :items="items"
    :content="{ align: 'start', side: 'top' }"
    :ui="{ content: 'w-80', itemDescription: 'whitespace-normal', label: 'text-muted' }"
    @update:open="$event && load()"
  >
    <UButton
      color="neutral"
      variant="ghost"
      icon="i-lucide-sliders-horizontal"
      trailing-icon="i-lucide-chevron-down"
      :label="label"
      :aria-label="t('autonomy.inConversation', { mode: label })"
      class="max-w-full min-w-0"
    />
  </UDropdownMenu>
</template>
