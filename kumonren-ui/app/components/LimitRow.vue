<script setup lang="ts">
import type { paths } from '~/types/api'
import type { Outcome } from '~/utils/outcome'

type Limit =
  paths['/api/v1/limits']['get']['responses'][200]['content']['application/json']['limits'][number]

const props = defineProps<{
  entry: Limit
  changeable: boolean
  busy: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()

const api = useHub()
const open = ref(false)
const typed = ref('')

const whose = computed(() =>
  props.entry.kind === 'team' ? `Team ${props.entry.id}` : props.entry.name,
)
const state = computed(() => {
  const { limit_micro: limit, used_micro: used } = props.entry
  if (limit === null) return undefined
  if (used >= limit) return 'Used up'
  return used >= limit * 0.8 ? 'Nearly used up' : undefined
})

function choose() {
  open.value = true
  const { limit_micro: limit } = props.entry
  typed.value = limit === null ? '' : String(limit / 1_000_000)
}

async function set(limitMicro: number | null) {
  const path = { kind: props.entry.kind, id: props.entry.id }
  const done = await props.change(() =>
    outcome(
      api.PUT('/api/v1/limits/{kind}/{id}', {
        params: { path },
        body: { limit_micro: limitMicro },
      }),
    ),
  )
  if (done) open.value = false
}

function save() {
  const limitMicro = microdollars(typed.value)
  if (limitMicro !== undefined) return set(limitMicro)
}
</script>

<template>
  <li class="space-y-2 py-2.5 text-sm">
    <div class="flex flex-wrap items-center gap-2">
      <p class="min-w-0 grow">
        <span class="font-semibold wrap-anywhere text-highlighted">{{ whose }}</span>
        <span class="block text-muted tabular-nums">
          Spent {{ dollars(entry.used_micro) }}
          {{ entry.limit_micro === null ? '. No limit.' : `of ${dollars(entry.limit_micro)}.` }}
        </span>
      </p>
      <span v-if="state" class="flex items-center gap-1.5 text-error">
        <UIcon name="i-lucide-triangle-alert" class="size-4" />{{ state }}
      </span>
      <UButton
        v-if="changeable"
        :aria-label="`Change the limit of ${whose}`"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="choose"
      >
        Change limit
      </UButton>
    </div>
    <form v-if="open" class="flex flex-wrap gap-2" @submit.prevent="save">
      <UInput
        v-model="typed"
        type="number"
        step="any"
        :aria-label="`Limit of ${whose} in dollars`"
      />
      <UButton type="submit" :disabled="busy || microdollars(typed) === undefined">
        Save limit
      </UButton>
      <UButton
        v-if="entry.limit_micro !== null"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="set(null)"
      >
        Remove limit
      </UButton>
      <UButton color="neutral" variant="ghost" @click="open = false">Cancel</UButton>
    </form>
  </li>
</template>
