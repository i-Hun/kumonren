<script setup lang="ts">
import AgentsPage from '~/pages/agents/index.vue'

const team = String(useRoute().params.team)
</script>

<template>
  <AgentsPage :team="team" />
</template>
