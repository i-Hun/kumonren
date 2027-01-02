<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import { sameJson, type McpServer, type ServerText } from '~/utils/mcpServers'
import type { Failure, Outcome } from '~/utils/outcome'

const props = defineProps<{
  server: McpServer
  teams: string[]
  busy: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
  /** Shows the server without a way to change it. */
  readonly?: boolean
}>()

const api = useHub()
/** Only an administrator may ask a server at its address. */
const session = useSessionStore()
const path = computed(() => ({ path: { name: props.server.name } }))
const open = ref<'tools' | 'key' | null>(null)
const text = computed(() => (props.server.text ? readText(props.server.text) : null))
const personal = computed(() => !!text.value && text.value.key !== 'shared')

const users = computed(() =>
  props.server.teams
    ? t('admin.teamList', { teams: props.server.teams.join(', ') })
    : t('admin.everyone'),
)
const keyState = computed(() => {
  const kept = props.server.key_header
  if (personal.value) {
    return kept ? t('admin.secretStored') : t('admin.eachAccount')
  }
  return kept ? t('admin.keyStored', { header: kept }) : t('admin.noKey')
})

// What the editor shows: the text in use, or with what the server says now.
const draft = ref<ServerText>()
const left = ref<string[]>([])
const asked = reactive({ header: '', value: '' })
// The key to keep, for as long as its form is open.
const secret = reactive({ header: '', value: '' })
const reading = ref(false)
const readProblem = shallowRef<Failure>()

function show(part: 'tools' | 'key') {
  open.value = open.value === part ? null : part
  draft.value = text.value ?? undefined
  left.value = []
  readProblem.value = undefined
  secret.header = personal.value ? 'client_secret' : (props.server.key_header ?? 'authorization')
  secret.value = asked.value = asked.header = ''
}

/** Adds the tools that the server has and agents do not get, and drops those it has no more. */
async function readAgain() {
  const current = draft.value
  if (!current || reading.value) return
  reading.value = true
  readProblem.value = undefined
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
    // The published text decides, not a draft of an earlier read.
    const published = readText(props.server.text!).tools
    const kept = new Map(published.map((tool) => [tool.name, tool]))
    left.value = said.tools.map((tool) => tool.name).filter((name) => !kept.has(name))
    // Only the published text may let agents see error text, never what the server says.
    const tools = said.tools.map(({ show_error_text: _, ...tool }) => {
      const old = kept.get(tool.name)
      return {
        ...tool,
        mode: old?.mode ?? tool.mode,
        ...(old?.show_error_text !== undefined && { show_error_text: old.show_error_text }),
      }
    })
    draft.value = { ...current, protocol: said.protocol, tools }
  } else if (!answer.ok) readProblem.value = answer
  reading.value = false
}

async function save(chosen: { text: ServerText; teams: string[] | null }) {
  // The published text stays the same version, when only the teams changed. The
  // editor's text may already differ from it after the tools were read again.
  const published = props.server.text!
  const sent = sameJson(chosen.text, readText(published)) ? published : JSON.stringify(chosen.text)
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
          <UBadge v-if="!server.on">{{ t('admin.off') }}</UBadge>
        </p>
        <p v-if="text" class="max-w-prose">{{ text.description }}</p>
        <p v-if="text" class="text-muted">
          <code class="font-mono text-xs wrap-anywhere">{{ text.url }}</code>
          {{ t('admin.toolCount', { n: numberText(text.tools.length) }, text.tools.length) }}
          {{ users }} {{ keyState }}
        </p>
      </div>
      <p v-if="readonly && text" class="font-mono text-xs wrap-anywhere">
        {{ text.tools.map((tool) => tool.name).join(', ') }}
      </p>
      <template v-if="!readonly">
        <UButton
          v-if="text"
          :aria-label="t('admin.serverTools', { name: server.name })"
          :aria-expanded="open === 'tools'"
          color="neutral"
          variant="outline"
          @click="show('tools')"
        >
          {{ t('admin.toolsTeams') }}
        </UButton>
        <UButton
          v-if="text"
          :aria-label="t('admin.serverKey', { name: server.name })"
          :aria-expanded="open === 'key'"
          color="neutral"
          variant="outline"
          @click="show('key')"
        >
          {{ t('admin.key') }}
        </UButton>
        <UButton
          :aria-label="
            server.on
              ? t('admin.disable', { name: server.name })
              : t('admin.enable', { name: server.name })
          "
          color="neutral"
          variant="outline"
          :disabled="busy"
          @click="switchTo(!server.on)"
        >
          {{ server.on ? t('admin.switchOff') : t('admin.switchOn') }}
        </UButton>
      </template>
    </div>

    <template v-if="open === 'tools' && draft">
      <div v-if="session.administrator" class="flex max-w-xl flex-wrap items-end gap-2">
        <UFormField v-if="!personal" :label="t('admin.readHeader')">
          <UInput
            v-model="asked.header"
            class="font-mono"
            :placeholder="t('admin.keyHeaderExample')"
          />
        </UFormField>
        <UFormField v-if="!personal" :label="t('admin.readKey')">
          <UInput v-model="asked.value" type="password" autocomplete="off" />
        </UFormField>
        <UButton color="neutral" variant="outline" :loading="reading" @click="readAgain">
          {{ t('admin.readAgain') }}
        </UButton>
      </div>
      <ErrorNote v-if="readProblem" :text="serverProblem(readProblem)" />
      <McpServerEditor
        :text="draft"
        :left="left"
        :chosen-teams="server.teams ?? []"
        :teams="teams"
        :busy="busy"
        :submit="t('admin.save')"
        @save="save"
        @cancel="open = null"
      />
    </template>

    <form v-if="open === 'key'" class="grid max-w-xl gap-3" @submit.prevent="keep">
      <p class="max-w-prose">
        {{ personal ? t('admin.storeSecret') : t('admin.storeKey') }}
      </p>
      <UFormField v-if="!personal" :label="t('admin.header')">
        <UInput
          v-model="secret.header"
          class="w-full font-mono"
          :aria-label="t('admin.keyHeader')"
        />
      </UFormField>
      <UFormField
        :label="personal ? t('admin.clientSecret') : t('admin.value')"
        :help="personal ? undefined : t('admin.headerValue')"
      >
        <UInput
          v-model="secret.value"
          type="password"
          autocomplete="off"
          class="w-full"
          :aria-label="t('admin.keyValue')"
        />
      </UFormField>
      <p v-if="!server.on" role="status">{{ t('admin.serverOff') }}</p>
      <div class="flex flex-wrap gap-2">
        <UButton type="submit" :loading="busy" :disabled="!secret.value || !server.on">
          {{ t('admin.keepKey') }}
        </UButton>
        <UButton
          v-if="server.key_header"
          color="error"
          variant="outline"
          :disabled="busy"
          @click="forget"
        >
          {{ t('admin.forgetKey') }}
        </UButton>
        <UButton color="neutral" variant="ghost" @click="open = null">{{
          t('admin.cancel')
        }}</UButton>
      </div>
    </form>
  </li>
</template>
