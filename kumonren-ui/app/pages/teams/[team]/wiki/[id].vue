<script setup lang="ts">
import WikiPage from '~/pages/wiki/[id].vue'

const team = String(useRoute().params.team)
</script>

<template>
  <WikiPage :team="team" />
</template>
