<script setup lang="ts">
import mark from '../../../app/assets/icons/mark.svg?raw'
import small from '../../../app/assets/icons/mark-small.svg?raw'

const { large = false } = defineProps<{ large?: boolean }>()
</script>

<template>
  <!-- eslint-disable-next-line vue/no-v-html -- our own file, read when the site is built -->
  <span class="mark" aria-hidden="true" v-html="large ? mark : small" />
</template>
