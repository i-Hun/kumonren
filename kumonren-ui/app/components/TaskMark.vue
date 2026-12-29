<script setup lang="ts">
import type { components } from '~/types/api'

type Status = components['schemas']['BoardTask']['status'] | 'draft'

defineProps<{ status: Status }>()

const marks: Record<Status, [string, string]> = {
  draft: ['i-lucide-pencil', 'text-muted'],
  todo: ['i-lucide-circle-dashed', 'text-muted'],
  ready: ['i-lucide-circle', 'text-lead'],
  running: ['i-lucide-loader-circle', 'text-lead motion-safe:animate-spin'],
  blocked: ['i-lucide-hand', 'text-error'],
  review: ['i-lucide-eye', 'text-lead'],
  done: ['i-lucide-circle-check', 'text-lead'],
  cancelled: ['i-lucide-circle-x', 'text-muted'],
}
</script>

<template>
  <UIcon :name="marks[status][0]" class="size-4.5 shrink-0" :class="marks[status][1]" />
</template>
