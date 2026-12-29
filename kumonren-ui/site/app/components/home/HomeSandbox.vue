<script setup lang="ts">
const lines = [
  '$ env | grep KEY',
  'nothing found',
  '$ curl https://pastebin.example',
  'blocked: not on the list',
  '$ curl https://docs.example/health',
  '200 OK',
  '$ python check_links.py',
  '318 pages checked',
]
const { step } = useStory(
  useTemplateRef('scene'),
  lines.map((_, i) => 0.5 + i * 0.62),
)
</script>

<template>
  <div id="sandbox" ref="scene" class="half dark">
    <h2>Commands run in a sandbox without keys</h2>
    <p>
      Each sandbox has its own disk and reaches only the addresses that an administrator has listed.
    </p>
    <div class="term" role="group" aria-label="Commands in a sandbox">
      <p v-for="line in lines.slice(0, step)" :key="line">
        <b v-if="line.startsWith('blocked')">{{ line }}</b>
        <template v-else>{{ line }}</template>
      </p>
    </div>
  </div>
</template>
