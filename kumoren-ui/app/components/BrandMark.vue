<script setup lang="ts">
/** The large mark has details that a small one cannot hold. */
const { large = false } = defineProps<{ large?: boolean }>()
</script>

<template>
  <NuxtLink
    to="/"
    class="flex text-highlighted"
    :class="large ? 'flex-col gap-6 text-2xl font-extrabold' : 'items-center gap-2.5 font-semibold'"
  >
    <UIcon
      :name="large ? 'i-kumoren-mark' : 'i-kumoren-mark-small'"
      :class="large ? 'size-24' : 'size-8'"
    />
    Kumoren
  </NuxtLink>
</template>
