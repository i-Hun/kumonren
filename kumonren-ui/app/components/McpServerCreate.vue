<script setup lang="ts">
import type { ServerText } from '~/utils/mcpServers'
import type { Outcome } from '~/utils/outcome'

const props = defineProps<{
  teams: string[]
  /** The names of the servers that are there. */
  taken: string[]
  busy: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()

const api = useHub()

const name = ref('')
const url = ref('')
const header = ref('authorization')
const value = ref('')
const keep = ref<boolean | 'indeterminate'>(true)
const own = ref<boolean | 'indeterminate'>(false)
const client = reactive({
  authorization_endpoint: '',
  token_endpoint: '',
  client_id: '',
  scope: '',
})
const secret = ref('')
/** What the server said of itself, to choose from. */
const draft = ref<ServerText>()
const reading = ref(false)
const problem = ref('')
/** Where to sign in before the tools can be read, when the server asks for it. */
const signIn = ref('')

const nameError = computed(() => {
  const wanted = name.value.trim()
  if (wanted && !/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/.test(wanted)) {
    return 'Up to 63 lowercase letters, digits and inner hyphens.'
  }
  return props.taken.includes(wanted) ? 'There is a server with this name. Change it above.' : ''
})
const readable = computed(
  () =>
    name.value.trim() !== '' &&
    !nameError.value &&
    url.value.trim() !== '' &&
    (own.value !== true ||
      (client.authorization_endpoint.trim() !== '' &&
        client.token_endpoint.trim() !== '' &&
        client.client_id.trim() !== '')),
)
// What was read says nothing about another address or another key.
watch([url, header, value], () => {
  draft.value = undefined
  signIn.value = ''
})

async function read() {
  if (!readable.value || reading.value) return
  reading.value = true
  problem.value = ''
  signIn.value = ''
  draft.value = undefined
  const answer = await outcome(
    api.POST('/api/v1/mcp-server-drafts', {
      body: {
        url: url.value.trim(),
        // With a name the hub may set up a sign-in, unless a client is typed here.
        ...(own.value !== true && { name: name.value.trim() }),
        ...(value.value && { header: header.value.trim(), value: value.value }),
      },
    }),
  )
  if (!answer.ok) problem.value = serverProblem(answer)
  else if (answer.data.text) draft.value = readText(answer.data.text)
  else signIn.value = answer.data.sign_in ?? ''
  reading.value = false
}

const route = useRoute()
const router = useRouter()

/** The browser comes back from the provider of a server. */
async function cameBack() {
  const ended = route.query.sign_in
  if (!ended) return
  await router.replace({ query: {} })
  if (ended !== 'done') {
    problem.value = 'The sign-in did not go through. Read the tools again.'
    return
  }
  reading.value = true
  const answer = await outcome(api.POST('/api/v1/mcp-server-drafts/signed-in'))
  reading.value = false
  if (!answer.ok) {
    problem.value = serverProblem(answer)
    return
  }
  name.value = answer.data.name
  url.value = answer.data.url
  // The watch on the address has run before the draft is there.
  await nextTick()
  draft.value = readText(answer.data.text)
}

onMounted(cameBack)

const shown = computed<ServerText | undefined>(
  () =>
    draft.value &&
    (own.value === true
      ? {
          ...draft.value,
          key: {
            authorization_endpoint: client.authorization_endpoint.trim(),
            token_endpoint: client.token_endpoint.trim(),
            client_id: client.client_id.trim(),
            scope: client.scope.trim(),
          },
        }
      : draft.value),
)

/** The key that agents are to send, once the server is there. */
const kept = computed(() => {
  if (own.value === true)
    return secret.value ? { header: 'client_secret', value: secret.value } : null
  return keep.value === true && value.value
    ? { header: header.value.trim(), value: value.value }
    : null
})

async function add(chosen: { text: ServerText; teams: string[] | null }) {
  const path = { path: { name: name.value.trim() } }
  const key = kept.value
  const done = await props.change(async () => {
    const published = await outcome(
      api.PUT('/api/v1/mcp-servers/{name}', {
        params: path,
        body: { text: JSON.stringify(chosen.text), teams: chosen.teams },
      }),
    )
    if (!published.ok || !key) return published
    return outcome(api.PUT('/api/v1/mcp-servers/{name}/key', { params: path, body: key }))
  })
  if (done) {
    name.value = url.value = value.value = secret.value = ''
    draft.value = undefined
  }
}
</script>

<template>
  <PageSection title="Add a server">
    <form class="grid max-w-xl gap-5" @submit.prevent="read">
      <UFormField
        label="Name"
        help="Agents and people know the server by it."
        :error="nameError || undefined"
      >
        <UInput v-model="name" class="w-full font-mono" placeholder="crm" />
      </UFormField>
      <UFormField label="Address">
        <UInput v-model="url" class="w-full font-mono" placeholder="https://mcp.example/mcp" />
      </UFormField>
      <UCheckbox v-model="own" label="Each person signs in there with their own account" />
      <template v-if="own === true">
        <UFormField label="Address where a person allows access">
          <UInput v-model="client.authorization_endpoint" class="w-full font-mono" />
        </UFormField>
        <UFormField label="Address that gives tokens">
          <UInput v-model="client.token_endpoint" class="w-full font-mono" />
        </UFormField>
        <UFormField label="Client id">
          <UInput v-model="client.client_id" class="w-full font-mono" />
        </UFormField>
        <UFormField label="Scope" help="It may be empty.">
          <UInput v-model="client.scope" class="w-full font-mono" />
        </UFormField>
        <UFormField label="Client secret" help="Only if the provider gave one.">
          <UInput v-model="secret" type="password" autocomplete="off" class="w-full" />
        </UFormField>
      </template>
      <template v-else>
        <UFormField
          label="Key"
          help="Only if the server wants one: the whole value of the header, such as Bearer and the token."
        >
          <UInput
            v-model="value"
            type="password"
            autocomplete="off"
            class="w-full"
            aria-label="Key"
          />
        </UFormField>
        <template v-if="value">
          <UFormField label="Header of the key">
            <UInput v-model="header" class="w-full font-mono" />
          </UFormField>
          <UCheckbox v-model="keep" label="Agents send this key with their calls" />
        </template>
      </template>
      <ErrorNote v-if="problem" :text="problem" />
      <div v-if="signIn" role="status" class="space-y-3">
        <p>
          This server asks each person to sign in with their own account. Sign in with yours, so
          that its tools can be read. Kumonren does not keep this key.
        </p>
        <UButton :to="signIn" external>Sign in there</UButton>
      </div>
      <div>
        <UButton
          type="submit"
          :color="draft || signIn ? 'neutral' : 'primary'"
          :variant="draft || signIn ? 'outline' : 'solid'"
          :loading="reading"
          :disabled="!readable"
        >
          Read its tools
        </UButton>
      </div>
    </form>

    <McpServerEditor
      v-if="shown && !nameError && name.trim()"
      :text="shown"
      :chosen-teams="[]"
      :teams="teams"
      :busy="busy"
      submit="Add the server"
      @save="add"
      @cancel="draft = undefined"
    />
  </PageSection>
</template>
