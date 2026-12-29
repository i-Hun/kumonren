<script setup lang="ts">
/** `name` says what is copied, for a page with several blocks. */
const { command, name = '' } = defineProps<{ command: string; name?: string }>()

const label = ref('Copy')

async function copy() {
  try {
    await navigator.clipboard.writeText(command)
    label.value = 'Copied'
  } catch {
    label.value = 'Select the text to copy'
  }
  setTimeout(() => (label.value = 'Copy'), 1800)
}
</script>

<template>
  <pre tabindex="0">{{ command }}</pre>
  <button
    class="cpy"
    type="button"
    :aria-label="name ? `${label}: ${name}` : undefined"
    @click="copy"
  >
    {{ label }}
  </button>
</template>
