<script setup lang="ts">
import SkillVersionEditor from '~/components/SkillVersionEditor.vue'

definePageMeta({
  alias: '/agents/:name/versions/:version',
  key: (route) => route.fullPath,
})
</script>

<template>
  <SkillVersionEditor />
</template>
