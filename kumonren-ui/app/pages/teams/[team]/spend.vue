<script setup lang="ts">
import SpendPage from '~/pages/spend.vue'

const team = String(useRoute().params.team)
</script>

<template>
  <SpendPage :team="team" />
</template>
