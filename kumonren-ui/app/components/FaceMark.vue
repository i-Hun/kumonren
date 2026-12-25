<script setup lang="ts">
import { face } from '~/utils/face'

/** `sm` in a row and in the text, `xs` in a line of notes. Without a name: nobody. */
const { name = '', size = 'md' } = defineProps<{ name?: string; size?: 'xs' | 'sm' | 'md' }>()
const mark = computed(() => face(name))
const sizes = { xs: 'size-6', sm: 'size-7', md: 'size-8' }
</script>

<template>
  <span
    class="grid shrink-0 place-items-center rounded-full text-xs font-semibold"
    :class="[sizes[size], mark.letters ? 'face' : 'border border-dashed border-accented']"
    :data-hue="mark.letters ? mark.hue : undefined"
    aria-hidden="true"
    >{{ mark.letters }}</span
  >
</template>
