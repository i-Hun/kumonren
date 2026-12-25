<script setup lang="ts">
/** The agent waits for the person: the one box with a red edge. */
defineProps<{ title: string; icon: string }>()

const heading = useId()
</script>

<template>
  <section
    class="grid gap-3 rounded-xl border border-error/50 px-4 py-3.5"
    :aria-labelledby="heading"
  >
    <h2 :id="heading" class="flex gap-2.5 text-lg font-semibold text-error">
      <UIcon :name="icon" class="mt-0.5 size-5 shrink-0" />
      <span class="min-w-0 wrap-anywhere">{{ title }}</span>
    </h2>
    <slot />
  </section>
</template>
