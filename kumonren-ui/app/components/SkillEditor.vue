<script setup lang="ts">
import { t } from '~/utils/i18n'

const files = defineModel<{ path: string; text: string }[]>({ required: true })

function add() {
  files.value = [...files.value, { path: '', text: '' }]
}

function remove(index: number) {
  files.value = files.value.filter((_, other) => other !== index)
}
</script>

<template>
  <div class="space-y-4">
    <fieldset v-for="(file, index) in files" :key="index" class="space-y-2">
      <div class="flex items-center gap-2">
        <UInput v-model="file.path" :aria-label="t('library.filePath')" class="grow font-mono" />
        <UButton
          v-if="file.path !== 'SKILL.md'"
          color="neutral"
          variant="ghost"
          @click="remove(index)"
        >
          {{ t('library.removeFile') }}
        </UButton>
      </div>
      <UTextarea
        v-model="file.text"
        :aria-label="t('library.textOf', { path: file.path })"
        :rows="12"
        class="w-full font-mono"
      />
    </fieldset>
    <UButton color="neutral" variant="outline" @click="add">{{ t('library.addFile') }}</UButton>
  </div>
</template>
