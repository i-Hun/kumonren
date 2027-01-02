<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { ServerText } from '~/utils/mcpServers'
import type { Failure, Outcome } from '~/utils/outcome'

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
const previewToken = ref('')
/** What the server said of itself, to choose from. */
const draft = ref<ServerText>()
// Even an obsolete response can set the sign-in cookie, so wait for it to settle.
const reading = ref(false)
let previewRevision = 0
const problem = shallowRef<Failure | 'sign_in'>()
/** Where to sign in before the tools can be read, when the server asks for it. */
const signIn = ref('')

const nameError = computed(() => {
  const wanted = name.value.trim()
  if (wanted && !/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/.test(wanted)) {
    return t('admin.nameInvalid')
  }
  return props.taken.includes(wanted) ? t('admin.nameUsed') : ''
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
// A preview belongs to the address and credentials that were used to read it.
watch(
  [url, header, value, own, previewToken],
  () => {
    previewRevision += 1
    draft.value = undefined
    signIn.value = ''
    problem.value = undefined
  },
  { flush: 'sync' },
)

async function read() {
  if (!readable.value || reading.value) return
  const revision = previewRevision
  const manualOAuth = own.value === true
  const credential = manualOAuth ? previewToken.value : value.value
  reading.value = true
  problem.value = undefined
  signIn.value = ''
  draft.value = undefined
  try {
    const answer = await outcome(
      api.POST('/api/v1/mcp-server-drafts', {
        body: {
          url: url.value.trim(),
          // With a name the hub may set up a sign-in, unless a client is typed here.
          ...(!manualOAuth && { name: name.value.trim() }),
          ...(credential && {
            header: manualOAuth ? 'authorization' : header.value.trim(),
            value: credential,
          }),
        },
      }),
    )
    if (revision !== previewRevision) return
    if (!answer.ok) problem.value = answer
    else if (answer.data.text) draft.value = readText(answer.data.text)
    else signIn.value = answer.data.sign_in ?? ''
  } finally {
    reading.value = false
  }
}

const route = useRoute()
const router = useRouter()

/** The browser comes back from the provider of a server. */
async function cameBack() {
  const ended = route.query.sign_in
  if (!ended || reading.value) return
  const revision = previewRevision
  reading.value = true
  try {
    await router.replace({ query: {} })
    if (revision !== previewRevision) return
    if (ended !== 'done') {
      problem.value = 'sign_in'
      return
    }
    const answer = await outcome(api.POST('/api/v1/mcp-server-drafts/signed-in'))
    if (revision !== previewRevision) return
    if (!answer.ok) {
      problem.value = answer
      return
    }
    name.value = answer.data.name
    url.value = answer.data.url
    draft.value = readText(answer.data.text)
  } finally {
    reading.value = false
  }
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
  if (done) name.value = url.value = value.value = secret.value = previewToken.value = ''
}
</script>

<template>
  <PageSection :title="t('admin.newServer')">
    <form class="grid max-w-xl gap-5" @submit.prevent="read">
      <UFormField
        :label="t('admin.name')"
        :help="t('admin.serverNameHint')"
        :error="nameError || undefined"
      >
        <UInput v-model="name" class="w-full font-mono" :placeholder="t('admin.serverExample')" />
      </UFormField>
      <UFormField :label="t('admin.address')">
        <UInput
          v-model="url"
          class="w-full font-mono"
          :placeholder="t('admin.serverAddressExample')"
        />
      </UFormField>
      <UCheckbox v-model="own" :label="t('admin.ownAccount')" />
      <template v-if="own === true">
        <UFormField :label="t('admin.authorize')">
          <UInput v-model="client.authorization_endpoint" class="w-full font-mono" />
        </UFormField>
        <UFormField :label="t('admin.issueToken')">
          <UInput v-model="client.token_endpoint" class="w-full font-mono" />
        </UFormField>
        <UFormField :label="t('admin.clientId')">
          <UInput v-model="client.client_id" class="w-full font-mono" />
        </UFormField>
        <UFormField :label="t('admin.scope')" :help="t('admin.mayBeEmpty')">
          <UInput v-model="client.scope" class="w-full font-mono" />
        </UFormField>
        <UFormField :label="t('admin.clientSecret')" :help="t('admin.secretHint')">
          <UInput v-model="secret" type="password" autocomplete="off" class="w-full" />
        </UFormField>
        <!-- Nothing signs in with a typed client before the server is there. -->
        <UFormField :label="t('admin.onceKey')" :help="t('admin.onceKeyHint')">
          <UInput v-model="previewToken" type="password" autocomplete="off" class="w-full" />
        </UFormField>
      </template>
      <template v-else>
        <UFormField :label="t('admin.key')" :help="t('admin.headerHint')">
          <UInput
            v-model="value"
            type="password"
            autocomplete="off"
            class="w-full"
            :aria-label="t('admin.key')"
          />
        </UFormField>
        <template v-if="value">
          <UFormField :label="t('admin.keyHeader')">
            <UInput v-model="header" class="w-full font-mono" />
          </UFormField>
          <UCheckbox v-model="keep" :label="t('admin.sendKey')" />
        </template>
      </template>
      <ErrorNote
        v-if="problem"
        :text="problem === 'sign_in' ? t('admin.loginFailed') : serverProblem(problem)"
      />
      <div v-if="signIn" role="status" class="space-y-3">
        <p>
          {{ t('admin.serverLogin') }}
        </p>
        <UButton :to="signIn" external>{{ t('admin.signIn') }}</UButton>
      </div>
      <div>
        <UButton
          type="submit"
          :color="draft || signIn ? 'neutral' : 'primary'"
          :variant="draft || signIn ? 'outline' : 'solid'"
          :loading="reading"
          :disabled="!readable"
        >
          {{ t('admin.readTools') }}
        </UButton>
      </div>
    </form>

    <McpServerEditor
      v-if="shown && !nameError && name.trim()"
      :text="shown"
      :chosen-teams="[]"
      :teams="teams"
      :busy="busy"
      :submit="t('admin.addServer')"
      @save="add"
      @cancel="draft = undefined"
    />
  </PageSection>
</template>
