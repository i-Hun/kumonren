<script setup lang="ts">
/** What went wrong, in words. The frame and the icon say that it is an error. */
defineProps<{ text?: string; title?: string }>()
</script>

<template>
  <UAlert
    role="alert"
    color="error"
    variant="outline"
    icon="i-lucide-circle-alert"
    :title="title"
    :description="text"
  />
</template>
