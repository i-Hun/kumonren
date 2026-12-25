<script setup lang="ts">
import type { NuxtError } from '#app'

// The error page of Nuxt carries inline styles, which the policy refuses.
defineProps<{ error: NuxtError }>()
</script>

<template>
  <UApp>
    <LoneSheet>
      <h1 class="text-3xl font-bold text-highlighted">Something went wrong</h1>
      <p>Error {{ error.statusCode }}. Reload the page to try again.</p>
    </LoneSheet>
  </UApp>
</template>
