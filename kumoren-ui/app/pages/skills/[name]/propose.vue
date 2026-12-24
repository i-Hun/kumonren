<script setup lang="ts">
const route = useRoute()
const name = String(route.params.name)
const scope = String(route.query.scope ?? '')

const api = useHub()
const session = useSessionStore()
/** One id for these words, so a repeat after a lost answer sends nothing
 * twice. */
let id = randomId()
const base = ref<number>()
const files = ref<{ path: string; text: string }[]>([])
const from = ref('')
const note = ref('')
const problem = ref('')
const findings = ref<{ file: string; code: string; detail: string }[]>([])
const busy = ref(false)

const ownScope = computed(() => (session.person ? `personal/${session.person.id}` : ''))

async function load() {
  const read = await outcome(
    api.GET('/api/v1/skills/{name}', {
      params: { path: { name }, query: { scope } },
    }),
  )
  if (read.ok) {
    base.value = read.data.version
    files.value = read.data.files
  } else {
    problem.value = problemText(read)
  }
}

async function send() {
  if (base.value === undefined) return
  busy.value = true
  problem.value = ''
  findings.value = []
  const sent = await outcome(
    api.PUT('/api/v1/skill-proposals/{id}', {
      params: { path: { id } },
      body: {
        scope,
        name,
        from: from.value.trim() || ownScope.value,
        base: base.value,
        files: files.value,
        note: note.value,
      },
    }),
  )
  if (sent.ok) {
    await navigateTo(`/proposals/${id}`)
  } else {
    problem.value = problemText(sent)
    findings.value = sent.findings ?? []
    if (sent.status === 409) id = randomId()
  }
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = ''
  // Not over the text that the person has changed.
  if (base.value === undefined) return load()
})
</script>

<template>
  <ScrollPage :title="`Propose a change to ${name}`">
    <header>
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
  </ScrollPage>
</template>
