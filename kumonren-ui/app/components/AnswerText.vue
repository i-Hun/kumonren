<script setup lang="ts">
import { readAnswer } from '~/utils/answer'

const { answer } = defineProps<{ answer: string }>()

// A model wrote it: every part is shown as text and never as HTML.
const shown = computed(() => readAnswer(answer))

// Only a complete local turn address is a link. The rest, even markup, stays text.
// The capture keeps each link at an odd index between the surrounding words.
const turnAddress =
  /(?<=^|[\s("'`])(\/app\/(?:c|t\/[\w-]+)\/[\w-]+#turn-[\w-]+)(?=$|[\s)"'`]|[.,;:!?](?:\s|$))/
const parts = computed(() =>
  shown.value.kind === 'text' ? shown.value.text.split(turnAddress) : [],
)
</script>

<template>
  <p v-if="shown.kind === 'text'" class="max-w-prose wrap-anywhere whitespace-pre-wrap">
    <template v-for="(part, index) in parts" :key="index">
      <TurnLink v-if="index % 2" :link="part" />
      <template v-else>{{ part }}</template>
    </template>
  </p>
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
        <p>{{ change.store }} · {{ change.field }}: {{ change.kind }}</p>
        <ul v-if="change.sources.length > 0" class="mt-1 flex flex-wrap gap-2">
          <li
            v-for="(source, at) in change.sources"
            :key="at"
            class="rounded-md border border-default px-2.5 py-1 text-sm wrap-anywhere"
          >
            {{ source.report }} · {{ source.pointer }} = {{ source.value }}
          </li>
        </ul>
      </li>
    </ol>
    <details>
      <summary class="cursor-pointer text-sm text-muted">Full answer</summary>
      <pre class="mt-2 text-sm wrap-anywhere whitespace-pre-wrap">{{ shown.raw }}</pre>
    </details>
  </div>
</template>
