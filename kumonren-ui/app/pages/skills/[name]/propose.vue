<script setup lang="ts">
import SkillProposalEditor from '~/components/SkillProposalEditor.vue'

definePageMeta({ key: (route) => route.fullPath })
</script>

<template>
  <SkillProposalEditor />
</template>
