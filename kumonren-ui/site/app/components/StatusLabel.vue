<script setup lang="ts">
defineProps<{ state: 'run' | 'ask' | 'done' }>()
</script>

<template>
  <span class="st" :data-s="state"><slot /></span>
</template>
