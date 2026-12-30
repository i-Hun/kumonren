<script setup lang="ts">
import { teamMarkIcon } from '~/utils/teamSpace'

defineProps<{ mark: string }>()
</script>

<template>
  <span class="inline-grid size-10 shrink-0 place-items-center rounded-full bg-selected text-lead">
    <UIcon :name="teamMarkIcon(mark)" class="size-5" />
  </span>
</template>
