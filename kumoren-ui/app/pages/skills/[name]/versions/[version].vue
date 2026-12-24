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

const editable = computed(() => state.value === '' || state.value === 'draft')

async function load() {
  const history = await api.GET('/api/v1/skills/{name}/history', {
    params: { path: { name }, query: { scope } },
  })
  mayPublish.value = history.data?.may_publish ?? false
  const version = history.data?.versions.find((v) => v.version === number)
  if (version) {
    const shown = await api.GET('/api/v1/skills/{name}/versions/{version}', { params: at })
    if (shown.data) {
      state.value = version.state
      sha256.value = shown.data.sha256
      files.value = shown.data.files
      findings.value = shown.data.findings
    } else {
      problem.value = problemText(shown.error, shown.response.status)
    }
  } else if (!files.value.length) {
    // A new version starts from the one before it.
    const before = number > 1 && history.data
    const shown = before
      ? await api.GET('/api/v1/skills/{name}/versions/{version}', {
          params: { path: { name, version: number - 1 }, query: { scope } },
        })
      : undefined
    files.value = shown?.data?.files ?? [{ path: 'SKILL.md', text: newInstructions(name) }]
  }
  loaded.value = true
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
    await load()
    done.value = 'Saved.'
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
    await load()
    done.value = { submit: 'Sent to review.', publish: 'Published.', reject: 'Rejected.' }[step]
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
        <SkillEditor v-if="editable" v-model="files" />
        <SkillFiles v-else :files="files" />
        <SkillFindings :findings="findings" />
        <div class="flex flex-wrap gap-2">
          <template v-if="editable">
            <UButton :loading="busy" @click="save">Save draft</UButton>
            <UButton v-if="sha256" color="neutral" :loading="busy" @click="take('submit')">
              Send the saved draft to review
            </UButton>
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
