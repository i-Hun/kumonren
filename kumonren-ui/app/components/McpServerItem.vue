<script setup lang="ts">
import type { McpServer, ServerText } from '~/utils/mcpServers'
import type { Outcome } from '~/utils/outcome'

const props = defineProps<{
  server: McpServer
  teams: string[]
  busy: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()

const api = useHub()
const path = computed(() => ({ path: { name: props.server.name } }))
const open = ref<'tools' | 'key' | null>(null)
const text = computed(() => (props.server.text ? readText(props.server.text) : null))
const personal = computed(() => !!text.value && text.value.key !== 'shared')

const users = computed(() =>
  props.server.teams ? `Teams: ${props.server.teams.join(', ')}.` : 'Everybody.',
)
const keyState = computed(() => {
  const kept = props.server.key_header
  if (personal.value) {
    return `Each person connects their account.${kept ? ' The client secret is kept.' : ''}`
  }
  return kept ? `A key is kept, sent in ${kept}.` : 'No key.'
})

// What the editor shows: the text in use, or with what the server says now.
const draft = ref<ServerText>()
const left = ref<string[]>([])
const asked = reactive({ header: '', value: '' })
// The key to keep, for as long as its form is open.
const secret = reactive({ header: '', value: '' })
const reading = ref(false)
const readProblem = ref('')

function show(part: 'tools' | 'key') {
  open.value = open.value === part ? null : part
  draft.value = text.value ?? undefined
  left.value = []
  readProblem.value = ''
  secret.header = personal.value ? 'client_secret' : (props.server.key_header ?? 'authorization')
  secret.value = asked.value = asked.header = ''
}

/** Adds the tools that the server has and agents do not get, and drops those it has no more. */
async function readAgain() {
  const current = draft.value
  if (!current || reading.value) return
  reading.value = true
  readProblem.value = ''
  const answer = await outcome(
    api.POST('/api/v1/mcp-server-drafts', {
      body: {
        url: current.url,
        ...(asked.value && { header: asked.header || 'authorization', value: asked.value }),
      },
    }),
  )
  // Without a name the hub sets up no sign-in, so a success holds the text.
  if (answer.ok && answer.data.text) {
    const said = readText(answer.data.text)
    const kept = new Map(current.tools.map((tool) => [tool.name, tool.mode]))
    left.value = said.tools.map((tool) => tool.name).filter((name) => !kept.has(name))
    const tools = said.tools.map((tool) => ({ ...tool, mode: kept.get(tool.name) ?? tool.mode }))
    draft.value = { ...current, protocol: said.protocol, tools }
  } else if (!answer.ok) readProblem.value = serverProblem(answer)
  reading.value = false
}

async function save(chosen: { text: ServerText; teams: string[] | null; changed: boolean }) {
  // The same text stays the same version, when only the teams changed.
  const sent = chosen.changed ? JSON.stringify(chosen.text) : props.server.text!
  const done = await props.change(() =>
    outcome(
      api.PUT('/api/v1/mcp-servers/{name}', {
        params: path.value,
        body: { text: sent, teams: chosen.teams },
      }),
    ),
  )
  if (done) open.value = null
}

async function keep() {
  if (!secret.value) return
  const done = await props.change(() =>
    outcome(api.PUT('/api/v1/mcp-servers/{name}/key', { params: path.value, body: { ...secret } })),
  )
  if (done) open.value = null
}

async function forget() {
  const done = await props.change(() =>
    outcome(api.DELETE('/api/v1/mcp-servers/{name}/key', { params: path.value })),
  )
  if (done) open.value = null
}

function switchTo(on: boolean) {
  return props.change(() =>
    outcome(api.PUT('/api/v1/mcp-servers/{name}/on', { params: path.value, body: { on } })),
  )
}
</script>

<template>
  <li class="space-y-3 py-2.5 text-sm">
    <div class="flex flex-wrap items-center gap-2">
      <div class="mb-1 min-w-0 basis-full space-y-1">
        <p class="flex flex-wrap items-center gap-2">
          <span class="font-semibold wrap-anywhere text-highlighted">{{ server.name }}</span>
          <UBadge v-if="!server.on">Off</UBadge>
        </p>
        <p v-if="text" class="max-w-prose">{{ text.description }}</p>
        <p v-if="text" class="text-muted">
          <code class="font-mono text-xs wrap-anywhere">{{ text.url }}</code>
          {{ text.tools.length === 1 ? '1 tool.' : `${text.tools.length} tools.` }}
          {{ users }} {{ keyState }}
        </p>
      </div>
      <UButton
        v-if="text"
        :aria-label="`Tools and teams of ${server.name}`"
        :aria-expanded="open === 'tools'"
        color="neutral"
        variant="outline"
        @click="show('tools')"
      >
        Tools and teams
      </UButton>
      <UButton
        v-if="text"
        :aria-label="`Key of ${server.name}`"
        :aria-expanded="open === 'key'"
        color="neutral"
        variant="outline"
        @click="show('key')"
      >
        Key
      </UButton>
      <UButton
        :aria-label="`Switch ${server.on ? 'off' : 'on'} ${server.name}`"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="switchTo(!server.on)"
      >
        {{ server.on ? 'Switch off' : 'Switch on' }}
      </UButton>
    </div>

    <template v-if="open === 'tools' && draft">
      <div class="flex max-w-xl flex-wrap items-end gap-2">
        <UFormField v-if="!personal" label="Header, if the list needs a key">
          <UInput v-model="asked.header" class="font-mono" placeholder="authorization" />
        </UFormField>
        <UFormField v-if="!personal" label="Key to read the list">
          <UInput v-model="asked.value" type="password" autocomplete="off" />
        </UFormField>
        <UButton color="neutral" variant="outline" :loading="reading" @click="readAgain">
          Read the tools again
        </UButton>
      </div>
      <ErrorNote v-if="readProblem" :text="readProblem" />
      <McpServerEditor
        :text="draft"
        :left="left"
        :chosen-teams="server.teams ?? []"
        :teams="teams"
        :busy="busy"
        submit="Save"
        @save="save"
        @cancel="open = null"
      />
    </template>

    <form v-if="open === 'key'" class="grid max-w-xl gap-3" @submit.prevent="keep">
      <p class="max-w-prose">
        {{
          personal
            ? 'If the provider gave your client a secret, keep it here. Nobody can read it back.'
            : 'Every call of this server carries this key. Nobody can read it back.'
        }}
      </p>
      <UFormField v-if="!personal" label="Header">
        <UInput v-model="secret.header" class="w-full font-mono" aria-label="Header of the key" />
      </UFormField>
      <UFormField
        :label="personal ? 'Client secret' : 'Value'"
        :help="
          personal ? undefined : 'The whole value of the header, such as Bearer and the token.'
        "
      >
        <UInput
          v-model="secret.value"
          type="password"
          autocomplete="off"
          class="w-full"
          aria-label="Value of the key"
        />
      </UFormField>
      <p v-if="!server.on" role="status">Switch the server on first.</p>
      <div class="flex flex-wrap gap-2">
        <UButton type="submit" :loading="busy" :disabled="!secret.value || !server.on">
          Keep the key
        </UButton>
        <UButton
          v-if="server.key_header"
          color="error"
          variant="outline"
          :disabled="busy"
          @click="forget"
        >
          Forget the key
        </UButton>
        <UButton color="neutral" variant="ghost" @click="open = null">Cancel</UButton>
      </div>
    </form>
  </li>
</template>
