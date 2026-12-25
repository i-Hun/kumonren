<script setup lang="ts">
const route = useRoute()
const name = computed(() => String(route.params.name))
</script>

<template>
  <ConversationView :key="name" :address="{ team: null, name }" />
</template>
