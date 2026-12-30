<script setup lang="ts">
const { title } = defineProps<{ title: string }>()

useHead({ title: () => `${title} · Kumonren` })
</script>

<template>
  <PageFrame :title="title" large>
    <template v-if="$slots.mark" #mark><slot name="mark" /></template>
    <div class="overflow-y-auto px-4 pt-6 pb-10 md:px-8">
      <div class="max-w-column space-y-9">
        <slot />
      </div>
    </div>
  </PageFrame>
</template>
