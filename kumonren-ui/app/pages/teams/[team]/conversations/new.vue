<script setup lang="ts">
import ConversationStart from '~/pages/index.vue'

const team = String(useRoute().params.team)
</script>

<template>
  <ConversationStart :team="team" />
</template>
