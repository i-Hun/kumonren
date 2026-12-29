<script setup lang="ts">
import { t } from '~/utils/i18n'
</script>

<template>
  <ScrollPage :title="t('shell.notFound')">
    <h2 class="text-lg font-semibold text-highlighted">{{ t('shell.noPage') }}</h2>
    <div>
      <UButton to="/">{{ t('shell.newChat') }}</UButton>
    </div>
  </ScrollPage>
</template>
