<script setup lang="ts">
import type { components } from '~/types/api'

// `running` is the change of this person that the hub has not answered yet,
// `waits` is true while any change runs.
const props = defineProps<{
  person: components['schemas']['PersonAccess']
  running?: 'in' | 'out'
  waits: boolean
}>()
const emit = defineEmits<{ letIn: []; shutOut: [] }>()

const waiting = computed(() => props.person.access === 'waiting')
const letIn = computed(() => (waiting.value ? 'Let in' : 'Let in again'))
const askedOn = computed(() =>
  new Date(props.person.first_seen_at).toLocaleDateString('en-US', { dateStyle: 'long' }),
)
</script>

<template>
  <li class="flex flex-col gap-2 py-2.5 sm:flex-row sm:items-start sm:gap-3">
    <FaceMark :name="person.name" class="max-sm:hidden" />
    <div class="min-w-0 grow">
      <div class="flex flex-wrap items-center gap-x-2 gap-y-1">
        <strong class="min-w-0 font-semibold wrap-anywhere text-highlighted">{{
          person.name
        }}</strong>
        <!-- Plain words: a badge looks like the button "Shut out" beside it. -->
        <span v-if="person.administrator" class="text-sm">Administrator</span>
        <span
          v-if="person.access === 'shut_out'"
          class="flex items-center gap-1 text-sm text-muted"
        >
          <UIcon name="i-lucide-ban" class="size-4" />Shut out
        </span>
      </div>
      <p class="text-sm wrap-anywhere text-muted">{{ person.subject }}</p>
      <p v-if="waiting" class="text-sm text-muted">
        Asked on <time :datetime="person.first_seen_at">{{ askedOn }}</time>
      </p>
    </div>
    <div class="flex shrink-0 gap-2">
      <UButton
        v-if="person.access !== 'admitted'"
        :color="waiting ? 'primary' : 'neutral'"
        :variant="waiting ? 'solid' : 'outline'"
        :aria-label="`${letIn} ${person.name}`"
        :loading="running === 'in'"
        :disabled="waits"
        @click="emit('letIn')"
      >
        {{ letIn }}
      </UButton>
      <UButton
        v-if="person.access !== 'shut_out'"
        color="neutral"
        variant="outline"
        :aria-label="`Shut out ${person.name}`"
        :loading="running === 'out'"
        :disabled="waits"
        @click="emit('shutOut')"
      >
        Shut out
      </UButton>
    </div>
  </li>
</template>
