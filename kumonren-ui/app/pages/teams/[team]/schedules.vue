<script setup lang="ts">
import SchedulesPage from '~/pages/schedules.vue'

const team = String(useRoute().params.team)
</script>

<template>
  <SchedulesPage :team="team" />
</template>
