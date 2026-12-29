<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { LeftOut, SkillImport } from '~/utils/skillImport'

// Not under /skills: a skill may be called "import".
const api = useHub()
const session = useSessionStore()
const chat = useChatStore()
const agents = useAgents()

const kind = ref<'git' | 'archive'>('git')
const kinds = computed<{ value: typeof kind.value; label: string }[]>(() => [
  { value: 'git', label: t('library.gitSource') },
  { value: 'archive', label: t('library.archiveSource') },
])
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
  { label: t('library.ownSkills'), value: ownScope.value },
  ...(agents.value?.teams ?? []).map((one) => ({
    label: t('library.teamName', { name: one }),
    value: `team/${one}`,
  })),
  ...(session.administrator ? [{ label: t('library.company'), value: 'company' }] : []),
])

const busy = ref(false)
const problem = shallowRef<() => string>()
/** What the hub left out when it could import nothing. */
const refused = ref<LeftOut[]>([])
const imported = ref<SkillImport>()
const imports = ref<SkillImport[]>()
const listProblem = shallowRef<() => string>()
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
  listProblem.value = answer.ok ? undefined : () => importProblem(answer)
}

/** What to send, or nothing when the file is of no use. */
async function source() {
  if (kind.value === 'git') return { url: url.value.trim(), commit: commit.value.trim() }
  if (!file.value) return
  if (file.value.size === 0) {
    problem.value = () => t('library.fileEmpty')
  } else if (file.value.size > archiveLimit) {
    problem.value = () => importProblem({ status: 413, code: 'too_large' })
  } else {
    try {
      return { archive: await base64Of(file.value) }
    } catch {
      problem.value = () => t('library.fileUnreadable')
    }
  }
}

async function send() {
  if (busy.value || !ready.value) return
  busy.value = true
  problem.value = undefined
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
      problem.value = () => importProblem(answer)
      refused.value = answer.left_out ?? []
    }
    // Also after a lost answer: the list tells whether it was imported.
    await load()
  }
  busy.value = false
}

function by(person: string): string {
  return person === session.person?.id ? t('library.byYou') : t('library.byPerson', { person })
}

watch(scope, () => {
  problem.value = undefined
  refused.value = []
  imported.value = undefined
  imports.value = undefined
  return load()
})
useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('library.importSkills')">
    <section class="space-y-3">
      <p class="max-w-prose">
        {{ t('library.importIntro') }}
      </p>
      <ULink to="/skills">{{ t('library.backSkills') }}</ULink>
    </section>

    <form class="grid max-w-xl gap-5" @submit.prevent="send">
      <UFormField :label="t('library.importInto')">
        <USelect
          v-model="scope"
          :items="scopes"
          :disabled="busy"
          :aria-label="t('library.importInto')"
          class="w-full"
        />
      </UFormField>
      <ErrorNote
        v-if="chat.agentsProblem"
        :title="t('library.teamsFailed')"
        :text="chat.agentsProblem"
        :actions="[{ label: t('library.readAgain'), onClick: chat.loadAgents }]"
      />
      <URadioGroup
        v-model="kind"
        :legend="t('library.importFrom')"
        :items="kinds"
        :disabled="busy"
      />
      <template v-if="kind === 'git'">
        <UFormField :label="t('library.repositoryAddress')">
          <UInput
            v-model="url"
            class="w-full font-mono"
            :placeholder="t('shell.repositoryExample')"
          />
        </UFormField>
        <UFormField :label="t('library.commit')" :help="t('library.commitHelp')">
          <UInput v-model="commit" class="w-full font-mono" />
        </UFormField>
      </template>
      <UFormField v-else :label="t('library.archive')" :help="t('library.archiveHelp')">
        <UInput
          type="file"
          accept=".zip,.tgz,.gz"
          class="w-full"
          :disabled="busy"
          @change="file = ($event.target as HTMLInputElement).files?.[0]"
        />
      </UFormField>
      <UFormField :label="t('library.directory')" :help="t('library.directoryHelp')">
        <UInput v-model="path" class="w-full font-mono" :placeholder="t('shell.pathExample')" />
      </UFormField>
      <ErrorNote v-if="problem" :text="problem()" />
      <SkillLeftOut v-if="refused.length" :entries="refused" />
      <div>
        <UButton type="submit" :loading="busy" :disabled="!ready">{{
          t('library.import')
        }}</UButton>
      </div>
    </form>

    <PageSection v-if="imported" :title="t('library.importedNow')">
      <p role="status">{{ importCounts(imported) }}.</p>
      <SkillImportReport :imported="imported" />
    </PageSection>

    <PageSection :title="t('library.earlierImports')">
      <ErrorNote v-if="listProblem" :text="listProblem()" />
      <p v-else-if="!earlier" class="text-muted">{{ t('library.loading') }}</p>
      <p v-else-if="!earlier.length">{{ t('library.noImports') }}</p>
      <ul
        v-else
        :aria-label="t('library.earlierImports')"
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
