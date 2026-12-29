<script setup lang="ts">
const features = [
  ['boards', 'Team and personal boards'],
  ['parallel', 'Parallel agents'],
  ['wiki', 'Team wiki'],
  ['autonomy', 'Autonomy settings'],
  ['rights', 'Teams and rights'],
  ['sandbox', 'Sandboxes'],
  ['budget', 'Budgets'],
  ['hubs', 'MCP Hub and Skill Hub'],
  ['channels', 'Approvals in chat'],
  ['engine', 'Failover'],
]
</script>

<template>
  <nav class="index" aria-label="Features">
    <div class="wrap">
      <a v-for="[id, name] in features" :key="id" :href="`#${id}`">{{ name }}</a>
    </div>
  </nav>
</template>
