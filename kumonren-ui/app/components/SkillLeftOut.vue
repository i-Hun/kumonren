<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { LeftOut } from '~/utils/skillImport'

/** What of a package did not come in, and why. The list can be long. */
defineProps<{ entries: LeftOut[] }>()
</script>

<template>
  <ul
    :aria-label="t('library.leftOut')"
    tabindex="0"
    class="max-h-72 space-y-1 overflow-y-auto rounded-lg border border-default p-3 text-sm"
  >
    <li v-for="(one, index) in entries" :key="index" class="wrap-anywhere">
      {{ leftOutText(one) }}
    </li>
  </ul>
</template>
