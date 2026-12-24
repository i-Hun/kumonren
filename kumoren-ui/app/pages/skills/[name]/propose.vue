<script setup lang="ts">
const route = useRoute()
const name = String(route.params.name)
const scope = String(route.query.scope ?? '')

const api = useHubApi()
const { me } = useSession()
/** One id for these words, so a repeat after a lost answer sends nothing
 * twice. */
let id = newId()
const base = ref<number>()
const files = ref<{ path: string; text: string }[]>([])
const from = ref('')
const note = ref('')
const problem = ref('')
const findings = ref<{ file: string; code: string; detail: string }[]>([])
const busy = ref(false)

const ownScope = computed(() => (me.value ? `personal/${me.value.id}` : ''))

async function load() {
  const { data, error, response } = await api.GET('/api/v1/skills/{name}', {
    params: { path: { name }, query: { scope } },
  })
  if (data) {
    base.value = data.version
    files.value = data.files
  } else {
    problem.value = problemText(error, response.status)
  }
}

async function send() {
  if (base.value === undefined) return
  busy.value = true
  problem.value = ''
  findings.value = []
  const { error, response } = await api.PUT('/api/v1/skill-proposals/{id}', {
    params: { path: { id } },
    body: {
      scope,
      name,
      from: from.value.trim() || ownScope.value,
      base: base.value,
      files: files.value,
      note: note.value,
    },
  })
  if (response.ok) {
    await navigateTo(`/proposals/${id}`)
  } else {
    problem.value = problemText(error, response.status)
    findings.value = findingsOf(error)
    if (response.status === 409) id = newId()
  }
  busy.value = false
}

onMounted(load)
</script>

<template>
  <SignedIn>
    <div class="space-y-4">
      <header>
        <h1 class="text-2xl font-semibold text-highlighted">Propose a change to {{ name }}</h1>
        <p class="text-sm text-muted">{{ scope }}</p>
        <ULink :to="skillPage(scope, name)">Back to the skill</ULink>
      </header>
      <form v-if="base !== undefined" class="space-y-4" @submit.prevent="send">
        <fieldset :disabled="busy">
          <SkillEditor v-model="files" />
        </fieldset>
        <UInput v-model="note" aria-label="Why" placeholder="Why, for the owner" class="w-full" />
        <UInput
          v-model="from"
          aria-label="Scope that proposes"
          :placeholder="ownScope"
          class="w-full"
        />
        <UButton type="submit" :loading="busy" :disabled="!note.trim()">Send the proposal</UButton>
      </form>
      <SkillFindings :findings="findings" />
      <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    </div>
  </SignedIn>
</template>
