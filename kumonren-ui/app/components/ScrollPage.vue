<script setup lang="ts">
const { title } = defineProps<{ title: string }>()

useHead({ title: () => `${title} · Kumonren` })
</script>

<template>
  <PageFrame :title="title">
    <div class="overflow-y-auto px-4 py-5 md:px-6">
      <div class="mx-auto max-w-[46rem] space-y-6">
        <slot />
      </div>
    </div>
  </PageFrame>
</template>
