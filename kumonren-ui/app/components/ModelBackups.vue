<script setup lang="ts">
import { t } from '~/utils/i18n'

const { models, primary, disabled } = defineProps<{
  models: string[]
  primary: string | null
  disabled?: boolean
}>()
const backups = defineModel<string[]>({ required: true })
const offered = computed(() =>
  models
    .filter((name) => name !== primary && !backups.value.includes(name))
    .map((name) => ({ label: name, value: name })),
)
const list = useTemplateRef<HTMLElement>('list')

function move(from: number, to: number) {
  const next = [...backups.value]
  const [name] = next.splice(from, 1)
  next.splice(to, 0, name!)
  backups.value = next
  // The pressed button may be disabled now; keep the keyboard on the row.
  nextTick(() => {
    const row = list.value?.querySelectorAll('li')[to]
    row?.querySelector<HTMLButtonElement>('button:not(:disabled)')?.focus()
  })
}

function add(name: string | undefined) {
  if (name) backups.value = [...backups.value, name]
}

function remove(name: string) {
  backups.value = backups.value.filter((one) => one !== name)
}
</script>

<template>
  <fieldset class="space-y-2">
    <legend class="text-sm font-medium">{{ t('modelPurposes.backups') }}</legend>
    <p class="max-w-prose text-sm text-muted">{{ t('modelPurposes.backupsHint') }}</p>
    <ol ref="list" :aria-label="t('modelPurposes.backups')" class="space-y-1">
      <li v-for="(name, index) in backups" :key="name" class="flex items-center gap-2">
        <span class="min-w-0 flex-1">{{ index + 1 }}. {{ name }}</span>
        <UButton
          icon="i-lucide-arrow-up"
          color="neutral"
          variant="outline"
          size="sm"
          :aria-label="t('modelPurposes.moveUp', { model: name })"
          :disabled="disabled || index === 0"
          @click="move(index, index - 1)"
        />
        <UButton
          icon="i-lucide-arrow-down"
          color="neutral"
          variant="outline"
          size="sm"
          :aria-label="t('modelPurposes.moveDown', { model: name })"
          :disabled="disabled || index === backups.length - 1"
          @click="move(index, index + 1)"
        />
        <UButton
          icon="i-lucide-x"
          color="neutral"
          variant="outline"
          size="sm"
          :aria-label="t('modelPurposes.removeBackup', { model: name })"
          :disabled="disabled"
          @click="remove(name)"
        />
      </li>
    </ol>
    <USelect
      :key="backups.length"
      :items="offered"
      :placeholder="t('modelPurposes.addBackup')"
      :aria-label="t('modelPurposes.addBackup')"
      :disabled="disabled || !offered.length"
      class="w-full"
      @update:model-value="add"
    />
  </fieldset>
</template>
