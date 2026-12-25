<script setup lang="ts">
import type { AlertProps } from '@nuxt/ui'

/** What went wrong, in words. The frame and the icon say that it is an error. */
const {
  text = undefined,
  title = undefined,
  actions = undefined,
} = defineProps<{
  text?: string
  title?: string
  /** A past error should not interrupt a screen reader. */
  quiet?: boolean
  /** What the person can do about it. */
  actions?: AlertProps['actions']
}>()

// The main color is for the one main action, not for a way out of an error.
const buttons = computed(() =>
  actions?.map((action) => ({ color: 'neutral' as const, variant: 'outline' as const, ...action })),
)
</script>

<template>
  <UAlert
    :role="quiet ? undefined : 'alert'"
    color="error"
    variant="outline"
    icon="i-lucide-circle-alert"
    :title="title"
    :description="text"
    :actions="buttons"
    :ui="title ? { description: 'text-default' } : undefined"
  />
</template>
