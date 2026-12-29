<script setup lang="ts">
const board = usePersonalBoard()
useHead({ title: () => `${board.title} · Kumonren` })
</script>

<template>
  <TaskBoard :key="board.key" :board="board" />
</template>
