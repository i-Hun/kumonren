<script setup lang="ts">
const { state, load } = useSession()
onMounted(load)
</script>

<template>
  <p v-if="state === 'loading'">Loading…</p>
  <section v-else-if="state === 'out'" class="space-y-4">
    <h1 class="text-2xl font-semibold text-highlighted">Sign in first</h1>
    <p>Sign in on the current pages, then come back here.</p>
    <UButton to="/" external>Open the current pages</UButton>
  </section>
  <p v-else-if="state === 'failed'" role="alert" class="text-error">
    The hub did not answer. Reload the page to try again.
  </p>
  <slot v-else />
</template>
