<script setup lang="ts">
/** A part of a page, with its own heading. */
defineProps<{ title?: string }>()
</script>

<template>
  <section class="min-w-0 space-y-3">
    <h2 v-if="title" class="text-lg font-semibold wrap-anywhere text-highlighted">{{ title }}</h2>
    <slot />
  </section>
</template>
