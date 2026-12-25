<script setup lang="ts">
import type { NuxtError } from '#app'

// The error page of Nuxt carries inline styles, which the policy refuses.
defineProps<{ error: NuxtError }>()
</script>

<template>
  <UApp>
    <UContainer class="max-w-column space-y-4 py-24">
      <h1 class="text-2xl font-extrabold text-highlighted">Something went wrong</h1>
      <p>Error {{ error.statusCode }}. Reload the page to try again.</p>
    </UContainer>
  </UApp>
</template>
