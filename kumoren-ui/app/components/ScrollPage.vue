<script setup lang="ts">
const { title } = defineProps<{ title: string }>()

useHead({ title: () => `${title} · Kumoren` })
</script>

<template>
  <PageFrame :title="title" large>
    <div class="overflow-y-auto px-4 pt-6 pb-16 md:px-6">
      <div class="mx-auto max-w-column space-y-10">
        <slot />
      </div>
    </div>
  </PageFrame>
</template>
