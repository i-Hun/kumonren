<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { NuxtError } from '#app'

// The error page of Nuxt carries inline styles, which the policy refuses.
defineProps<{ error: NuxtError }>()
</script>

<template>
  <UApp>
    <LoneSheet>
      <h1 class="text-3xl font-bold text-highlighted">{{ t('shell.unexpected') }}</h1>
      <p>{{ t('shell.reload', { code: error.statusCode }) }}</p>
    </LoneSheet>
  </UApp>
</template>
