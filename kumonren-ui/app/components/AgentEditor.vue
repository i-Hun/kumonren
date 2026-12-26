<script setup lang="ts">
/** An agent is one file, so there is nothing to name, add or remove. */
const files = defineModel<{ path: string; text: string }[]>({ required: true })

function write(index: number, text: string) {
  files.value = files.value.map((file, other) => (other === index ? { ...file, text } : file))
}
</script>

<template>
  <div class="space-y-4">
    <div v-for="(file, index) in files" :key="file.path" class="space-y-2">
      <h2 class="font-mono text-xs text-muted">{{ file.path }}</h2>
      <UTextarea
        :model-value="file.text"
        :aria-label="`Text of ${file.path}`"
        :rows="18"
        class="w-full font-mono"
        @update:model-value="write(index, String($event))"
      />
    </div>
  </div>
</template>
