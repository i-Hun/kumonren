<script setup lang="ts">
import type { LeftOut, SkillImport } from '~/utils/skillImport'

// Not under /skills: a skill may be called "import".
const api = useHub()
const session = useSessionStore()
const chat = useChatStore()
const agents = useAgents()

const kind = ref<'git' | 'archive'>('git')
const kinds: { value: typeof kind.value; label: string }[] = [
  { value: 'git', label: 'A commit of a repository' },
  { value: 'archive', label: 'An archive from this computer' },
]
const url = ref('')
const commit = ref('')
const path = ref('')
const file = ref<File>()
// The field of the file goes away with its choice, so the file does too.
watch(kind, () => (file.value = undefined))

const ownScope = computed(() => (session.person ? `personal/${session.person.id}` : ''))
const chosen = ref('')
const scope = computed({
  get: () => chosen.value || ownScope.value,
  set: (value) => (chosen.value = value),
})
/** Where one usually writes. The hub decides, also when it is not in this list. */
const scopes = computed(() => [
  { label: 'Your own skills', value: ownScope.value },
  ...(agents.value?.teams ?? []).map((one) => ({ label: `Team ${one}`, value: `team/${one}` })),
  ...(session.administrator ? [{ label: 'The whole company', value: 'company' }] : []),
])

const busy = ref(false)
const problem = ref('')
/** What the hub left out when it could import nothing. */
const refused = ref<LeftOut[]>([])
const imported = ref<SkillImport>()
const imports = ref<SkillImport[]>()
const listProblem = ref('')
/** Grows with each reading: a late answer is of another choice. */
let reading = 0

const earlier = computed(() => imports.value?.filter((one) => one.id !== imported.value?.id))
const ready = computed(() =>
  kind.value === 'git'
    ? url.value.trim() !== '' && commit.value.trim() !== ''
    : file.value !== undefined,
)

async function load() {
  if (!scope.value) return
  const now = ++reading
  const answer = await outcome(
    api.GET('/api/v1/skill-imports', { params: { query: { scope: scope.value } } }),
  )
  if (now !== reading) return
  imports.value = answer.ok ? answer.data.imports : undefined
  listProblem.value = answer.ok ? '' : importProblem(answer)
}

/** What to send, or nothing when the file is of no use. */
async function source() {
  if (kind.value === 'git') return { url: url.value.trim(), commit: commit.value.trim() }
  if (!file.value) return
  if (file.value.size === 0) {
    problem.value = 'The file is empty.'
  } else if (file.value.size > archiveLimit) {
    problem.value = importProblem({ status: 413, code: 'too_large' })
  } else {
    try {
      return { archive: await base64Of(file.value) }
    } catch {
      problem.value = 'The browser could not read the file. Choose it again.'
    }
  }
}

async function send() {
  if (busy.value || !ready.value) return
  busy.value = true
  problem.value = ''
  refused.value = []
  imported.value = undefined
  const wanted = await source()
  if (wanted) {
    const answer = await outcome(
      api.POST('/api/v1/skill-imports', {
        params: { query: { scope: scope.value } },
        body: { ...wanted, ...(path.value.trim() && { path: path.value.trim() }) },
      }),
    )
    if (answer.ok) {
      imported.value = answer.data
    } else {
      problem.value = importProblem(answer)
      refused.value = answer.left_out ?? []
    }
    // Also after a lost answer: the list tells whether it was imported.
    await load()
  }
  busy.value = false
}

function by(person: string): string {
  return person === session.person?.id ? 'by you' : `by ${person}`
}

watch(scope, () => {
  problem.value = ''
  refused.value = []
  imported.value = undefined
  imports.value = undefined
  return load()
})
useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Import skills">
    <section class="space-y-3">
      <p class="max-w-prose">
        Take ready skills from a repository or an archive. Each becomes a draft that you read, send
        to review and publish like your own. Nothing of the package is run or put in use.
      </p>
      <ULink to="/skills">Back to the skills</ULink>
    </section>

    <form class="grid max-w-xl gap-5" @submit.prevent="send">
      <UFormField label="Import into">
        <USelect
          v-model="scope"
          :items="scopes"
          :disabled="busy"
          aria-label="Import into"
          class="w-full"
        />
      </UFormField>
      <ErrorNote
        v-if="chat.agentsProblem"
        title="Could not read your teams"
        :text="chat.agentsProblem"
        :actions="[{ label: 'Read again', onClick: chat.loadAgents }]"
      />
      <URadioGroup v-model="kind" legend="From" :items="kinds" :disabled="busy" />
      <template v-if="kind === 'git'">
        <UFormField label="Address of the repository">
          <UInput
            v-model="url"
            class="w-full font-mono"
            placeholder="https://github.com/owner/repository"
          />
        </UFormField>
        <UFormField
          label="Commit"
          help="The full one. A branch or a tag can change, so the hub refuses it."
        >
          <UInput v-model="commit" class="w-full font-mono" />
        </UFormField>
      </template>
      <UFormField v-else label="Archive" help="A ZIP or a tar.gz, up to 10 MB.">
        <UInput
          type="file"
          accept=".zip,.tgz,.gz"
          class="w-full"
          :disabled="busy"
          @change="file = ($event.target as HTMLInputElement).files?.[0]"
        />
      </UFormField>
      <UFormField label="Directory" help="Only this directory of the package. Empty for all of it.">
        <UInput v-model="path" class="w-full font-mono" placeholder="skills/invoices" />
      </UFormField>
      <ErrorNote v-if="problem" :text="problem" />
      <SkillLeftOut v-if="refused.length" :entries="refused" />
      <div>
        <UButton type="submit" :loading="busy" :disabled="!ready">Import</UButton>
      </div>
    </form>

    <PageSection v-if="imported" title="Imported now">
      <p role="status">{{ importCounts(imported) }}.</p>
      <SkillImportReport :imported="imported" />
    </PageSection>

    <PageSection title="Earlier imports">
      <ErrorNote v-if="listProblem" :text="listProblem" />
      <p v-else-if="!earlier" class="text-muted">Loading…</p>
      <p v-else-if="!earlier.length">There is none here yet.</p>
      <ul
        v-else
        aria-label="Earlier imports"
        class="divide-y divide-default border-y border-default"
      >
        <li v-for="one in earlier" :key="one.id" class="py-2.5">
          <details>
            <summary class="cursor-pointer text-sm wrap-anywhere">
              <span class="font-semibold">{{ sourceText(one.source) }}</span>
              <span class="ml-2 text-muted">
                {{ dateTime(one.imported_at) }}, {{ by(one.imported_by) }}, {{ importCounts(one) }}
              </span>
            </summary>
            <SkillImportReport :imported="one" class="mt-3" />
          </details>
        </li>
      </ul>
    </PageSection>
  </ScrollPage>
</template>
