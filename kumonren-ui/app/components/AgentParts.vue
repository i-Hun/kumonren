<script setup lang="ts">
import type { components } from '~/types/api'
import { addEntry, entriesOf, type AgentList } from '~/utils/agentFile'

type Part = components['schemas']['AgentPart']

/** The tools and skills that the agent of a scope can name, to put into its file. */
const props = defineProps<{ scope: string }>()
const files = defineModel<{ path: string; text: string }[]>({ required: true })

const api = useHub()
const parts = ref<{ tools: Part[]; skills: Part[] }>()
const problem = ref('')
const words = ref('')

const text = computed(() => files.value.find((file) => file.path === 'AGENT.md')?.text ?? '')

const lists = computed(() =>
  (
    [
      ['tools', 'Tools'],
      ['skills', 'Skills'],
    ] as const
  ).map(([list, title]) => {
    const named = entriesOf(text.value, list)
    const wanted = words.value.trim().toLowerCase()
    return {
      list,
      title,
      readable: named !== null,
      parts: (parts.value?.[list] ?? [])
        .filter((part) => `${part.name} ${part.description}`.toLowerCase().includes(wanted))
        .map((part) => ({ ...part, named: named?.includes(part.name) ?? false })),
    }
  }),
)

function add(list: AgentList, name: string) {
  const changed = addEntry(text.value, list, name)
  if (changed === null) return
  files.value = files.value.map((file) =>
    file.path === 'AGENT.md' ? { ...file, text: changed } : file,
  )
}

async function load() {
  const read = await outcome(
    api.GET('/api/v1/agent-parts', { params: { query: { scope: props.scope } } }),
  )
  if (read.ok) {
    parts.value = read.data
    problem.value = ''
  } else {
    problem.value = problemText(read)
  }
}

useWhenSignedIn(load)
</script>

<template>
  <section aria-label="What the agent can use" class="space-y-3">
    <ErrorNote v-if="problem" :text="problem" />
    <template v-else-if="parts">
      <UInput v-model="words" aria-label="Find a tool or skill" class="w-full" />
      <div v-for="group in lists" :key="group.list" class="space-y-1">
        <h2 class="text-lg font-semibold text-highlighted">{{ group.title }}</h2>
        <p v-if="!group.readable" class="text-sm text-muted">
          Write `{{ group.list }}` by hand: this page cannot add to the form that it has.
        </p>
        <p v-if="!group.parts.length" class="text-sm text-muted">Nothing to add.</p>
        <ul v-else class="max-h-72 divide-y divide-default overflow-y-auto border-y border-default">
          <li v-for="part in group.parts" :key="part.name" class="flex items-start gap-2 py-2">
            <div class="mr-auto min-w-0">
              <p class="font-mono text-xs wrap-anywhere">{{ part.name }}</p>
              <p class="text-sm text-muted">{{ part.description }}</p>
            </div>
            <span v-if="part.named" class="text-sm text-muted">Named</span>
            <UButton
              v-else
              size="xs"
              color="neutral"
              variant="outline"
              :aria-label="`Add ${part.name}`"
              :disabled="!group.readable"
              @click="add(group.list, part.name)"
            >
              Add
            </UButton>
          </li>
        </ul>
      </div>
    </template>
    <p v-else class="text-sm text-muted">Loading…</p>
  </section>
</template>
