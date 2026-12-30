<script setup lang="ts">
import SkillsPage from '~/pages/skills/index.vue'

const team = String(useRoute().params.team)
</script>

<template>
  <SkillsPage :team="team" />
</template>
