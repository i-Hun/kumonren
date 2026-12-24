<script setup lang="ts">
defineProps<{ findings: { file: string; code: string; detail: string }[] }>()
</script>

<template>
  <ul v-if="findings.length" class="list-disc pl-5 text-error">
    <li v-for="(finding, index) in findings" :key="index">
      {{ finding.file || 'The skill' }}: {{ finding.code.replaceAll('_', ' ') }}
      {{ finding.detail }}
    </li>
  </ul>
</template>
