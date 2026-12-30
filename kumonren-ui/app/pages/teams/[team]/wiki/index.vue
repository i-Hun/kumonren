<script setup lang="ts">
import WikiList from '~/pages/wiki/index.vue'

const team = String(useRoute().params.team)
</script>

<template>
  <WikiList :team="team" />
</template>
