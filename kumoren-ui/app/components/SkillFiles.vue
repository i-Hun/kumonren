<script setup lang="ts">
// The text of a skill is shown as text, never as HTML.
defineProps<{ files: { path: string; text: string }[] }>()
</script>

<template>
  <div class="space-y-4">
    <section v-for="file in files" :key="file.path" class="space-y-1">
      <h3 class="font-mono text-sm text-muted">{{ file.path }}</h3>
      <pre class="overflow-x-auto rounded-md bg-elevated p-3 text-sm whitespace-pre-wrap">{{
        file.text
      }}</pre>
    </section>
  </div>
</template>
