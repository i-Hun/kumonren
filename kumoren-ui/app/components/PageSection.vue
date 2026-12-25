<script setup lang="ts">
/** A part of a page under a line of ink, with its own heading. */
defineProps<{ title?: string }>()
</script>

<template>
  <section class="space-y-4 border-t border-inverted pt-4">
    <h2 v-if="title" class="text-lg font-semibold wrap-anywhere text-highlighted">{{ title }}</h2>
    <slot />
  </section>
</template>
