<script setup lang="ts">
import SkillDetail from '~/components/SkillDetail.vue'

definePageMeta({
  alias: '/agents/:name',
  key: (route) => route.fullPath,
})
</script>

<template>
  <SkillDetail />
</template>
