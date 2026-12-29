<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'
import { addEntry, entriesOf, type AgentList } from '~/utils/agentFile'

type Part = components['schemas']['AgentPart']

/** The tools and skills that the agent of a scope can name, to put into its file. */
const { parts } = defineProps<{ parts: { tools: Part[]; skills: Part[] } }>()
const files = defineModel<{ path: string; text: string }[]>({ required: true })

const words = ref('')

const text = computed(() => files.value.find((file) => file.path === 'AGENT.md')?.text ?? '')

const lists = computed(() =>
  (
    [
      ['tools', t('library.tools')],
      ['skills', t('library.skills')],
    ] as const
  ).map(([list, title]) => {
    const named = entriesOf(text.value, list)
    const wanted = words.value.trim().toLowerCase()
    return {
      list,
      title,
      readable: named !== null,
      parts: parts[list]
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
</script>

<template>
  <section :aria-label="t('library.availableParts')" class="space-y-3">
    <UInput v-model="words" :aria-label="t('library.findPart')" class="w-full" />
    <div v-for="group in lists" :key="group.list" class="space-y-1">
      <h2 class="text-lg font-semibold text-highlighted">{{ group.title }}</h2>
      <p v-if="group.list === 'tools'" class="text-sm text-muted">
        {{ t('library.delegationTool') }} <code>split_task</code>.
      </p>
      <p v-if="!group.readable" class="text-sm text-muted">
        {{ t('library.manualList', { list: group.list }) }}
      </p>
      <p v-if="!group.parts.length" class="text-sm text-muted">{{ t('library.nothingToAdd') }}</p>
      <ul v-else class="max-h-72 divide-y divide-default overflow-y-auto border-y border-default">
        <li v-for="part in group.parts" :key="part.name" class="flex items-start gap-2 py-2">
          <div class="mr-auto min-w-0">
            <p class="font-mono text-xs wrap-anywhere">{{ part.name }}</p>
            <p class="text-sm text-muted">{{ part.description }}</p>
          </div>
          <span v-if="part.named" class="text-sm text-muted">{{ t('library.named') }}</span>
          <UButton
            v-else
            size="xs"
            color="neutral"
            variant="outline"
            :aria-label="t('library.addPart', { name: part.name })"
            :disabled="!group.readable"
            @click="add(group.list, part.name)"
          >
            {{ t('library.add') }}
          </UButton>
        </li>
      </ul>
    </div>
  </section>
</template>
