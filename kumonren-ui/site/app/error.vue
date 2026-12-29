<script setup lang="ts">
import type { NuxtError } from '#app'

const { error } = defineProps<{ error: NuxtError }>()

const missing = computed(() => error.statusCode === 404)
useHead({ title: 'Page not found, Kumonren' })
</script>

<template>
  <SiteHeader />
  <main id="main" class="wrap lost">
    <h1>{{ missing ? 'This page does not exist' : 'The page did not load' }}</h1>
    <p v-if="missing">It may have moved. Look for it in the documentation.</p>
    <p v-else>Load it again. If that does not help, report it on GitHub.</p>
    <p>
      <a class="btn" href="/kumonren/docs/search/">Search the documentation</a>
    </p>
  </main>
  <SiteFooter />
</template>
