<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { paths } from '~/types/api'

const route = useRoute()
const team = typeof route.params.team === 'string' ? route.params.team : undefined
const agent = /^\/(?:teams\/[^/]+\/)?agents\//.test(route.path)
const page = agent ? agentPage : skillPage
const name = String(route.params.name)
const number = Number(route.params.version)
const session = useSessionStore()
const scope = team ? `team/${team}` : String(route.query.scope ?? '')
/** The template that the first version of an agent starts from. */
const template = agent && number === 1 ? String(route.query.template ?? '') : ''

const api = useHub()
const parts =
  shallowRef<paths['/api/v1/agent-parts']['get']['responses'][200]['content']['application/json']>()
const at = { path: { name, version: number }, query: { scope } }
const files = ref<{ path: string; text: string }[]>([])
const findings = ref<{ file: string; code: string; detail: string }[]>([])
/** `undefined` until the version exists. */
const sha256 = ref<string>()
const state = ref('')
const mayPublish = ref(false)
const problem = shallowRef<() => string>()
const done = shallowRef<() => string>()
const busy = ref(false)
const loaded = ref(false)
/** The files as the hub has them. */
const saved = ref('')
const unsaved = computed(() => JSON.stringify(files.value) !== saved.value)

const editable = computed(() => state.value === '' || state.value === 'draft')

/** The tools of the template that are not here and that the file still names. */
const absent = ref<string[]>([])
const notHere = computed(() => {
  const text = files.value.find((file) => file.path === 'AGENT.md')?.text ?? ''
  const named = entriesOf(text, 'tools')
  return absent.value.filter((tool) => named?.includes(tool) ?? true)
})

/** The text of the template, or null when it cannot be had. */
async function templateText(): Promise<string | null> {
  const read = await outcome(
    api.GET('/api/v1/agent-templates', { params: { query: { scope, name } } }),
  )
  if (!read.ok) {
    problem.value = () => problemText(read)
    return null
  }
  const found = read.data.templates.find((one) => one.name === template)
  if (!found) {
    problem.value = () => t('library.missingTemplate')
    return null
  }
  absent.value = found.missing
  return found.text
}

async function load(keepDraft = false): Promise<boolean> {
  loaded.value = false
  const history = await outcome(
    api.GET('/api/v1/skills/{name}/history', {
      params: { path: { name }, query: { scope } },
    }),
  )
  // Only "there is no such skill" means that this may be a new one.
  if (!history.ok && history.status !== 404) {
    problem.value = () => problemText(history)
    return false
  }
  const known = history.ok ? history.data : null
  mayPublish.value = known?.may_publish ?? false
  const version = known?.versions.find((v) => v.version === number)
  // A 404 can also hide a scope. Only a writer can read the parts of that scope.
  if ((agent && (!version || version.state === 'draft')) || !history.ok) {
    const read = await outcome(api.GET('/api/v1/agent-parts', { params: { query: { scope } } }))
    if (!read.ok) {
      problem.value = () => problemText(read)
      return false
    }
    parts.value = read.data
  }
  if (keepDraft && files.value.length && (!version || version.state === 'draft')) {
    loaded.value = true
    return true
  }
  const start = template ? await templateText() : undefined
  if (start === null) return false
  if (version) {
    const shown = await outcome(api.GET('/api/v1/skills/{name}/versions/{version}', { params: at }))
    if (!shown.ok) {
      problem.value = () => problemText(shown)
      return false
    }
    state.value = version.state
    sha256.value = shown.data.sha256
    files.value = shown.data.files
    findings.value = shown.data.findings
    saved.value = JSON.stringify(files.value)
  } else if (!files.value.length) {
    // A new version starts from the one before it. Without that text the
    // person would write over all of it unawares.
    if (number > 1 && known) {
      const before = await outcome(
        api.GET('/api/v1/skills/{name}/versions/{version}', {
          params: { path: { name, version: number - 1 }, query: { scope } },
        }),
      )
      if (!before.ok) {
        problem.value = () => problemText(before)
        return false
      }
      files.value = before.data.files
    } else {
      files.value = agent
        ? [{ path: 'AGENT.md', text: start ?? newAgent(name) }]
        : [{ path: 'SKILL.md', text: newInstructions(name) }]
    }
  }
  loaded.value = true
  return true
}

async function save() {
  busy.value = true
  problem.value = undefined
  done.value = undefined
  const answer = await outcome(
    api.PUT('/api/v1/skills/{name}/versions/{version}', {
      params: at,
      body: { files: files.value, ...(sha256.value ? { seen: sha256.value } : {}) },
    }),
  )
  if (answer.ok) {
    if (await load()) done.value = () => t('library.saved')
  } else {
    problem.value = () => problemText(answer)
    if (answer.status === 403 || answer.status === 404) loaded.value = false
  }
  busy.value = false
}

async function take(step: 'submit' | 'publish' | 'reject') {
  if (!sha256.value) return
  busy.value = true
  problem.value = undefined
  done.value = undefined
  const answer = await outcome(
    api.POST('/api/v1/skills/{name}/versions/{version}/steps', {
      params: at,
      body: { step, sha256: sha256.value },
    }),
  )
  if (answer.ok) {
    if (await load()) {
      done.value = {
        submit: () => t('library.sentReview'),
        publish: () => t('library.publishedNotice'),
        reject: () => t('library.rejectedNotice'),
      }[step]
    }
  } else {
    problem.value = () => problemText(answer)
    if (answer.status === 403 || answer.status === 404) loaded.value = false
    if (answer.findings?.length) findings.value = answer.findings
  }
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = undefined
  // Not over the text that the person has changed.
  return load(unsaved.value)
})
</script>

<template>
  <ScrollPage :title="t('library.versionOf', { name, version: numberText(number) })">
    <header>
      <p class="text-sm text-muted">
        {{ scopeName(scope, session.person) }} {{ stateWords(state) }}
      </p>
      <ULink :to="page(scope, name, '', team)">{{
        agent ? t('library.backAgent') : t('library.backSkill')
      }}</ULink>
    </header>
    <template v-if="loaded">
      <div :class="agent && 'grid gap-6 xl:grid-cols-[minmax(0,1fr)_18rem]'">
        <fieldset v-if="editable" class="min-w-0" :disabled="busy">
          <AgentEditor v-if="agent" v-model="files" />
          <SkillEditor v-else v-model="files" />
        </fieldset>
        <SkillFiles v-else :files="files" class="min-w-0" />
        <!-- What the check found stands beside the text of an agent. -->
        <div class="min-w-0 space-y-4">
          <SkillFindings
            :findings="findings"
            :whole="agent ? t('library.wholeAgent') : undefined"
          />
          <p v-if="editable && notHere.length" role="note" class="text-sm">
            {{ t('library.missing') }}
            <span class="font-mono text-xs wrap-anywhere">{{ notHere.join(', ') }}</span>.
            {{ t('library.absentHelp') }}
          </p>
          <AgentParts v-if="agent && editable && parts" v-model="files" :parts="parts" />
        </div>
      </div>
      <div class="flex flex-wrap gap-2">
        <template v-if="editable">
          <UButton :loading="busy" @click="save">{{ t('library.saveDraft') }}</UButton>
          <UButton
            v-if="sha256"
            color="neutral"
            variant="outline"
            :loading="busy"
            :disabled="unsaved"
            @click="take('submit')"
          >
            {{ t('library.submitReview') }}
          </UButton>
          <span v-if="sha256 && unsaved" class="text-sm text-muted">{{
            t('library.saveFirst')
          }}</span>
        </template>
        <template v-else-if="state === 'in_review' && mayPublish">
          <UButton :loading="busy" @click="take('publish')">{{ t('library.publish') }}</UButton>
          <UButton color="neutral" variant="outline" :loading="busy" @click="take('reject')">
            {{ t('library.reject') }}
          </UButton>
        </template>
      </div>
    </template>
    <p v-if="done" role="status">{{ done() }}</p>
    <ErrorNote v-if="problem" :text="problem()" />
  </ScrollPage>
</template>
