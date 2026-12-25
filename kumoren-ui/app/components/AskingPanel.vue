<script setup lang="ts">
/** The agent waits for the person: the one place that a red line marks. */
defineProps<{ title: string; icon: string }>()

const heading = useId()
</script>

<template>
  <section class="grid gap-4 border-l-4 border-error py-1 pl-5" :aria-labelledby="heading">
    <h2 :id="heading" class="flex gap-2.5 text-lg font-semibold text-highlighted">
      <UIcon :name="icon" class="mt-0.5 size-5.5 shrink-0 text-error" />
      <span class="min-w-0 wrap-anywhere">{{ title }}</span>
    </h2>
    <slot />
  </section>
</template>
