<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { ServerText, ServerTool, ToolMode } from '~/utils/mcpServers'

/**
 * Chooses what of a server agents get, who may use it and which calls ask.
 * `text` is what is in use now or what the server said of itself.
 */
const props = defineProps<{
  text: ServerText
  /** Those whom the server is for now, none for everybody. */
  chosenTeams: string[]
  /** Every team of the company. */
  teams: string[]
  /** Tools of `text` that are not offered yet. */
  left?: string[]
  busy: boolean
  submit: string
}>()
const emit = defineEmits<{
  save: [{ text: ServerText; teams: string[] | null; changed: boolean }]
  cancel: []
}>()

const description = ref('')
const audience = ref<'everybody' | 'teams'>('everybody')
const forTeams = ref<string[]>([])
const offered = ref<Record<string, boolean | 'indeterminate'>>({})
const options = computed(toolModes)
const modes = ref<Record<string, ToolMode>>({})

watch(
  () => props.text.description,
  (said) => (description.value = said),
  { immediate: true },
)
// Another list of tools starts the choice anew, another sign-in does not.
watch(
  () => props.text.tools,
  (tools) => {
    offered.value = Object.fromEntries(
      tools.map((tool) => [tool.name, !props.left?.includes(tool.name)]),
    )
    modes.value = Object.fromEntries(tools.map((tool) => [tool.name, tool.mode]))
  },
  { immediate: true },
)
watch(
  () => props.chosenTeams,
  (chosen) => {
    audience.value = chosen.length ? 'teams' : 'everybody'
    forTeams.value = [...chosen]
  },
  { immediate: true },
)

const audiences = computed<{ value: typeof audience.value; label: string }[]>(() => [
  { value: 'everybody', label: t('admin.everybody') },
  { value: 'teams', label: t('admin.onlyTeams') },
])
const chosen = computed<ServerTool[]>(() =>
  props.text.tools
    .filter((tool) => offered.value[tool.name] === true)
    .map((tool) => ({ ...tool, mode: modes.value[tool.name]! })),
)
const valid = computed(
  () =>
    description.value.trim() !== '' &&
    chosen.value.length > 0 &&
    (audience.value === 'everybody' || forTeams.value.length > 0),
)

function save() {
  if (!valid.value || props.busy) return
  const text = { ...props.text, description: description.value, tools: chosen.value }
  emit('save', {
    text,
    teams: audience.value === 'everybody' ? null : forTeams.value,
    changed: JSON.stringify(text) !== JSON.stringify(props.text),
  })
}
</script>

<template>
  <form class="grid max-w-xl gap-5" @submit.prevent="save">
    <UFormField :label="t('admin.serverPurpose')" :help="t('admin.purposeHint')">
      <UTextarea v-model="description" class="w-full" :aria-label="t('admin.serverPurpose')" />
    </UFormField>
    <URadioGroup v-model="audience" :legend="t('admin.access')" :items="audiences" />
    <template v-if="audience === 'teams'">
      <UCheckboxGroup
        v-if="teams.length"
        v-model="forTeams"
        :legend="t('admin.teams')"
        :items="teams"
      />
      <p v-else>{{ t('admin.noTeams') }}</p>
    </template>
    <fieldset class="space-y-2">
      <legend class="font-medium text-highlighted">{{ t('admin.tools') }}</legend>
      <ul class="divide-y divide-default border-y border-default">
        <li
          v-for="tool in text.tools"
          :key="tool.name"
          class="flex flex-wrap items-start gap-2 py-2.5"
        >
          <UCheckbox
            v-model="offered[tool.name]"
            class="min-w-0 grow basis-60"
            :label="tool.name"
            :description="tool.description"
          />
          <p v-if="tool.remark" class="order-last basis-full text-sm text-muted">
            {{ tool.remark }}
          </p>
          <USelect
            v-model="modes[tool.name]"
            :items="options"
            :aria-label="t('admin.question', { name: tool.name })"
            :disabled="offered[tool.name] !== true"
            class="w-56"
          />
        </li>
      </ul>
    </fieldset>
    <div class="flex flex-wrap gap-2">
      <UButton type="submit" :loading="busy" :disabled="!valid">{{ submit }}</UButton>
      <UButton color="neutral" variant="ghost" @click="emit('cancel')">{{
        t('admin.cancel')
      }}</UButton>
    </div>
  </form>
</template>
