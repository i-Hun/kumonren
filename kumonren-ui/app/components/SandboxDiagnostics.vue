<script setup lang="ts">
import { t } from '~/utils/i18n'
import { problemText, type Failure } from '~/utils/outcome'
import type { components } from '~/types/api'

// How a sandbox runs or ended: without `person` one's own, with it the sandbox
// of that person, which only an administrator may read.
const { person = undefined } = defineProps<{ person?: { id: string; name: string } }>()

type Report = components['schemas']['SandboxDiagnostics']

const api = useHub()
const open = ref(false)
const report = shallowRef<Report>()
const problem = shallowRef<Failure>()
/** Grows with every reading: a late answer does not speak for a later one. */
let reading = 0

async function read() {
  const now = ++reading
  report.value = undefined
  problem.value = undefined
  const answer = await outcome(
    person
      ? api.GET('/api/v1/people/{id}/sandbox', { params: { path: { id: person.id } } })
      : api.GET('/api/v1/sandbox'),
  )
  if (now !== reading) return
  if (answer.ok) report.value = answer.data
  else problem.value = answer
}

watch(open, (is) => {
  if (is) void read()
  else reading += 1
})
watch(
  () => person?.id,
  () => (open.value = false),
)
</script>

<template>
  <UModal
    v-model:open="open"
    :title="person ? t('sandbox.titleOf', { name: person.name }) : t('sandbox.title')"
    :description="t('sandbox.hint')"
    :ui="{ title: 'wrap-anywhere' }"
  >
    <UButton
      color="neutral"
      variant="ghost"
      size="sm"
      icon="i-lucide-box"
      :aria-label="person ? t('sandbox.nameButton', { name: person.name }) : undefined"
    >
      {{ t('sandbox.button') }}
    </UButton>
    <template #body>
      <div class="grid min-w-0 grid-cols-1 gap-4">
        <template v-if="problem">
          <p v-if="problem.code === 'no_sandbox'">{{ t('sandbox.none') }}</p>
          <ErrorNote
            v-else
            :text="problemText(problem)"
            :actions="[{ label: t('admin.tryAgain'), onClick: () => void read() }]"
          />
        </template>
        <p v-else-if="!report" role="status" class="text-muted">{{ t('chat.loading') }}</p>
        <template v-else>
          <p class="font-semibold text-highlighted">{{ t(`sandbox.${report.state}`) }}</p>
          <p v-if="!report.recorded" class="text-muted">{{ t('sandbox.noDetails') }}</p>
          <template v-else>
            <section class="grid gap-2">
              <h3 class="font-semibold">{{ t('sandbox.now') }}</h3>
              <SandboxRun v-if="report.current" :run="report.current" />
              <p v-else class="text-muted">{{ t('sandbox.nothingNow') }}</p>
            </section>
            <section class="grid gap-2">
              <h3 class="font-semibold">{{ t('sandbox.before') }}</h3>
              <SandboxRun v-if="report.previous" :run="report.previous" />
              <p v-else class="text-muted">{{ t('sandbox.nothingBefore') }}</p>
            </section>
          </template>
        </template>
      </div>
    </template>
  </UModal>
</template>
