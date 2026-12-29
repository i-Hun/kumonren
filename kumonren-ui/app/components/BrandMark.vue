<script setup lang="ts">
/** The large mark has details that a small one cannot hold. It stands alone. */
const { large = false } = defineProps<{ large?: boolean }>()
</script>

<template>
  <UIcon v-if="large" name="i-kumonren-mark" class="size-20 text-highlighted" />
  <NuxtLink v-else to="/" class="flex items-center gap-2.5 text-xl font-semibold text-highlighted">
    <UIcon name="i-kumonren-mark-small" class="size-9" />
    Kumonren
  </NuxtLink>
</template>
