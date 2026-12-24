<script setup lang="ts">
const route = useRoute()
const name = String(route.params.name)
const number = Number(route.params.version)
const scope = String(route.query.scope ?? '')

const api = useHubApi()
const at = { path: { name, version: number }, query: { scope } }
const files = ref<{ path: string; text: string }[]>([])
const findings = ref<{ file: string; code: string; detail: string }[]>([])
/** `undefined` until the version exists. */
const sha256 = ref<string>()
const state = ref('')
const mayPublish = ref(false)
const problem = ref('')
const done = ref('')
const busy = ref(false)
const loaded = ref(false)
/** The files as the hub has them. */
const saved = ref('')
const unsaved = computed(() => JSON.stringify(files.value) !== saved.value)

const editable = computed(() => state.value === '' || state.value === 'draft')

async function load(): Promise<boolean> {
  const history = await api.GET('/api/v1/skills/{name}/history', {
    params: { path: { name }, query: { scope } },
  })
  // Only "there is no such skill" means that this may be a new one.
  if (!history.data && history.response.status !== 404) {
    problem.value = problemText(history.error, history.response.status)
    return false
  }
  mayPublish.value = history.data?.may_publish ?? false
  const version = history.data?.versions.find((v) => v.version === number)
  if (version) {
    const shown = await api.GET('/api/v1/skills/{name}/versions/{version}', { params: at })
    if (!shown.data) {
      problem.value = problemText(shown.error, shown.response.status)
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
    if (number > 1 && history.data) {
      const before = await api.GET('/api/v1/skills/{name}/versions/{version}', {
        params: { path: { name, version: number - 1 }, query: { scope } },
      })
      if (!before.data) {
        problem.value = problemText(before.error, before.response.status)
        return false
      }
      files.value = before.data.files
    } else {
      files.value = [{ path: 'SKILL.md', text: newInstructions(name) }]
    }
  }
  loaded.value = true
  return true
}

async function save() {
  busy.value = true
  problem.value = ''
  done.value = ''
  const { error, response } = await api.PUT('/api/v1/skills/{name}/versions/{version}', {
    params: at,
    body: { files: files.value, ...(sha256.value ? { seen: sha256.value } : {}) },
  })
  if (response.ok) {
    if (await load()) done.value = 'Saved.'
  } else {
    problem.value = problemText(error, response.status)
  }
  busy.value = false
}

async function take(step: 'submit' | 'publish' | 'reject') {
  if (!sha256.value) return
  busy.value = true
  problem.value = ''
  done.value = ''
  const { error, response } = await api.POST('/api/v1/skills/{name}/versions/{version}/steps', {
    params: at,
    body: { step, sha256: sha256.value },
  })
  if (response.ok) {
    if (await load()) {
      done.value = { submit: 'Sent to review.', publish: 'Published.', reject: 'Rejected.' }[step]
    }
  } else {
    problem.value = problemText(error, response.status)
    const found = findingsOf(error)
    if (found.length) findings.value = found
  }
  busy.value = false
}

onMounted(load)
</script>

<template>
  <SignedIn>
    <div class="space-y-4">
      <header>
        <h1 class="text-2xl font-semibold text-highlighted">{{ name }}, version {{ number }}</h1>
        <p class="text-sm text-muted">{{ scope }} {{ stateWords(state) }}</p>
        <ULink :to="skillPage(scope, name)">Back to the skill</ULink>
      </header>
      <template v-if="loaded">
        <fieldset v-if="editable" :disabled="busy">
          <SkillEditor v-model="files" />
        </fieldset>
        <SkillFiles v-else :files="files" />
        <SkillFindings :findings="findings" />
        <div class="flex flex-wrap gap-2">
          <template v-if="editable">
            <UButton :loading="busy" @click="save">Save draft</UButton>
            <UButton
              v-if="sha256"
              color="neutral"
              :loading="busy"
              :disabled="unsaved"
              @click="take('submit')"
            >
              Send to review
            </UButton>
            <span v-if="sha256 && unsaved" class="text-sm text-muted">Save the draft first.</span>
          </template>
          <template v-else-if="state === 'in_review' && mayPublish">
            <UButton :loading="busy" @click="take('publish')">Publish</UButton>
            <UButton color="error" variant="subtle" :loading="busy" @click="take('reject')">
              Reject
            </UButton>
          </template>
        </div>
      </template>
      <p v-if="done" role="status">{{ done }}</p>
      <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    </div>
  </SignedIn>
</template>
