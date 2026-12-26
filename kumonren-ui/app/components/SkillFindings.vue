<script setup lang="ts">
const { whole = 'The skill' } = defineProps<{
  findings: { file: string; code: string; detail: string }[]
  /** What a finding about no single file is about. */
  whole?: string
}>()
</script>

<template>
  <ul v-if="findings.length" class="space-y-1 text-error">
    <li v-for="(finding, index) in findings" :key="index" class="wrap-anywhere">
      <UIcon name="i-lucide-circle-alert" class="mr-1.5 inline-block size-4 align-text-bottom" />
      {{ finding.file || whole }}: {{ finding.code.replaceAll('_', ' ') }}
      {{ finding.detail }}
    </li>
  </ul>
</template>
