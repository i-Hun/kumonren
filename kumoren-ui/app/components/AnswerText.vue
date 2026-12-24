<script setup lang="ts">
import { readAnswer } from '~/utils/answer'

const { answer } = defineProps<{ answer: string }>()

// A model wrote it: every part is shown as text and never as HTML.
const shown = computed(() => readAnswer(answer))
</script>

<template>
  <p
    v-if="shown.kind === 'text'"
    class="text-base wrap-anywhere whitespace-pre-wrap"
    v-text="shown.text"
  />
  <pre v-else-if="shown.kind === 'other'" class="text-sm wrap-anywhere whitespace-pre-wrap">{{
    shown.raw
  }}</pre>
  <div v-else class="grid gap-4">
    <ul class="grid gap-1">
      <li v-for="total in shown.totals" :key="total.name">
        {{ total.name }}: {{ total.before }} → {{ total.after }} (change: {{ total.difference }})
      </li>
    </ul>
    <ol class="grid list-decimal gap-1.5 pl-5">
      <li v-for="(change, index) in shown.changes" :key="index">
        {{ change.store }} · {{ change.field }}: {{ change.kind }}
      </li>
    </ol>
    <details v-if="shown.sources.length > 0">
      <summary class="cursor-pointer text-sm text-muted">
        {{ shown.sources.length }} {{ shown.sources.length === 1 ? 'source' : 'sources' }}
      </summary>
      <ul class="mt-2 flex flex-wrap gap-2">
        <li
          v-for="(source, index) in shown.sources"
          :key="index"
          class="rounded-lg border border-default px-2.5 py-1 text-[0.8125rem] wrap-anywhere"
        >
          {{ source.report }} · {{ source.pointer }} = {{ source.value }}
        </li>
      </ul>
    </details>
    <details>
      <summary class="cursor-pointer text-sm text-muted">Full answer</summary>
      <pre class="mt-2 text-[0.8125rem] wrap-anywhere whitespace-pre-wrap">{{ shown.raw }}</pre>
    </details>
  </div>
</template>
