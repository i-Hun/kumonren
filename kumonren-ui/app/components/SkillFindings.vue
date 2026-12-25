<script setup lang="ts">
defineProps<{ findings: { file: string; code: string; detail: string }[] }>()
</script>

<template>
  <ul v-if="findings.length" class="space-y-1 text-error">
    <li v-for="(finding, index) in findings" :key="index" class="wrap-anywhere">
      <UIcon name="i-lucide-circle-alert" class="mr-1.5 inline-block size-4 align-text-bottom" />
      {{ finding.file || 'The skill' }}: {{ finding.code.replaceAll('_', ' ') }}
      {{ finding.detail }}
    </li>
  </ul>
</template>
