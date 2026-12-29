<script setup lang="ts">
const route = useRoute()
const board = useTeamBoard(String(route.params.team))
const id = String(route.params.task)
</script>

<template>
  <BoardTaskPage :id="id" :board="board" />
</template>
