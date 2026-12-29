<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'

const props = defineProps<{ team: { team: string; guidance: string }; busy: boolean }>()
const emit = defineEmits<{ save: [guidance: string] }>()
const draft = ref(props.team.guidance)
const bytes = computed(() => new TextEncoder().encode(draft.value).length)
const ready = computed(
  () => !props.busy && bytes.value <= 500 && draft.value !== props.team.guidance,
)

watch(
  () => props.team.guidance,
  (guidance) => {
    draft.value = guidance
  },
)
</script>

<template>
  <form
    :aria-label="t('library.extraction', { name: team.team })"
    class="max-w-prose space-y-2 border-t border-default pt-3"
    @submit.prevent="ready && emit('save', draft)"
  >
    <UFormField
      :label="t('library.teamExtraction', { name: team.team })"
      :help="t('library.guidanceHelp', { bytes: numberText(bytes) })"
      :error="bytes > 500 ? t('library.shorten') : undefined"
    >
      <UTextarea
        v-model="draft"
        :aria-label="t('library.guidance', { name: team.team })"
        class="w-full"
        :rows="2"
        :disabled="busy"
      />
    </UFormField>
    <UButton type="submit" :disabled="!ready">{{ t('library.saveGuidance') }}</UButton>
  </form>
</template>
