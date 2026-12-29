<script setup lang="ts">
const board = usePersonalBoard()
const id = String(useRoute().params.task)
</script>

<template>
  <BoardTaskPage :id="id" :board="board" />
</template>
