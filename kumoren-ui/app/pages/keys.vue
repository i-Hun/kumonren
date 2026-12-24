<script setup lang="ts">
import type { components } from '~/types/api'

type Key = components['schemas']['Key']

const api = useHubApi()
const keys = ref<Key[]>()
const away = ref(true)
const problem = ref('')
const busy = ref(false)

const name = ref('')
const team = ref('')
const agent = ref('')
const days = ref('90')
const limit = ref('5')

/** The new key. Its secret is nowhere else, so it stays until the page is left. */
const made = ref<{ name: string; secret: string; team: string }>()
const copied = ref(false)
/** The key that the person is about to change. */
const chosen = ref<{ id: string; act: 'revoke' | 'limit' | 'notify' }>()
const newLimit = ref('')

// A try whose answer was lost is sent again with the same key, so it makes one key.
let attempt = crypto.randomUUID()
watch([name, team, agent, days, limit], () => (attempt = crypto.randomUUID()))

const valid = computed(() => {
  const count = Number(days.value)
  return (
    name.value.trim() !== '' &&
    Number.isInteger(count) &&
    count >= 1 &&
    count <= 366 &&
    microdollars(limit.value) !== undefined
  )
})

const example = computed(() => {
  const root = made.value?.team ? `teams/${made.value.team}/sessions` : 'sessions'
  return [
    `curl ${window.location.origin}/api/v1/${root}/first/messages \\`,
    '  -H "authorization: Bearer $KUMOREN_KEY" \\',
    '  -H "idempotency-key: 1" \\',
    '  -H "content-type: application/json" \\',
    `  -d '{"text": "Hello"}'`,
  ].join('\n')
})

function agentOf(key: Key): string {
  if (key.agent) return key.team ? `${key.agent} in team ${key.team}` : key.agent
  return key.team ? `the agent of team ${key.team}` : 'your own agent'
}

function day(time: string): string {
  return new Date(time).toLocaleDateString()
}

async function load() {
  const { data, error, response } = await api.GET('/api/v1/keys')
  if (data) {
    keys.value = data.keys
    away.value = data.works_while_away
  } else problem.value = problemText(error, response.status)
}

/** One change at a time. The list is read again whatever came of it. */
async function change(send: () => Promise<{ error?: unknown; response: Response }>) {
  busy.value = true
  problem.value = ''
  const { error, response } = await send()
  if (response.ok) chosen.value = undefined
  else problem.value = problemText(error, response.status)
  await load()
  busy.value = false
}

function create() {
  const limitMicro = microdollars(limit.value)
  if (limitMicro === undefined) return
  const wanted = {
    name: name.value.trim(),
    team: team.value.trim() || null,
    agent: agent.value.trim() || null,
    days: Number(days.value),
    limit_micro: limitMicro,
  }
  return change(async () => {
    const answer = await api.POST('/api/v1/keys', {
      params: { header: { 'idempotency-key': attempt } },
      body: wanted,
    })
    if (answer.data) {
      made.value = { name: wanted.name, secret: answer.data.secret, team: wanted.team ?? '' }
      copied.value = false
      name.value = ''
      attempt = crypto.randomUUID()
    }
    return answer
  })
}

function revoke(id: string) {
  return change(() => api.DELETE('/api/v1/keys/{id}', { params: { path: { id } } }))
}

function setLimit(id: string) {
  const limitMicro = microdollars(newLimit.value)
  if (limitMicro === undefined) return
  return change(() =>
    api.PUT('/api/v1/keys/{id}', { params: { path: { id } }, body: { limit_micro: limitMicro } }),
  )
}

function chooseLimit(key: Key) {
  chosen.value = { id: key.id, act: 'limit' }
  newLimit.value = key.limit_micro === null ? '' : String(key.limit_micro / 1_000_000)
}

async function copy() {
  if (!made.value) return
  try {
    await navigator.clipboard.writeText(made.value.secret)
    copied.value = true
  } catch {
    problem.value = 'The browser did not allow copying. Select the key and copy it.'
  }
}

onMounted(load)
</script>

<template>
  <SignedIn>
    <div class="space-y-8">
      <section class="space-y-3">
        <h1 class="text-2xl font-semibold text-highlighted">Keys for programs</h1>
        <p>
          A script or a service with such a key asks one agent as you, and never gets more than you
          have. It cannot approve anything: a question of the agent waits for you.
        </p>
        <p v-if="!away" role="status">
          Kumoren may not work while you are away, so keys work only while you are signed in.
          <ULink to="/background" external class="underline">Change this</ULink>
        </p>
        <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
      </section>

      <section v-if="made" class="space-y-2" aria-label="The new key">
        <h2 class="text-lg font-semibold text-highlighted">{{ made.name }}</h2>
        <p>Copy the key now. Kumoren does not keep it and cannot show it again.</p>
        <div class="flex gap-2">
          <UInput
            :model-value="made.secret"
            readonly
            aria-label="Secret of the key"
            class="grow font-mono"
          />
          <UButton @click="copy">{{ copied ? 'Copied' : 'Copy' }}</UButton>
        </div>
        <pre class="overflow-x-auto text-sm"><code>{{ example }}</code></pre>
      </section>

      <section class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">Your keys</h2>
        <p v-if="keys && !keys.length">You have no keys.</p>
        <ul v-else class="space-y-3">
          <li v-for="key in keys" :key="key.id" class="space-y-1">
            <div class="flex items-center gap-3">
              <div class="grow">
                <span class="font-semibold">{{ key.name }}</span>
                <p class="text-sm text-muted">
                  Asks {{ agentOf(key) }}.
                  {{ key.state === 'works' ? 'Works until' : 'Ended on' }}
                  {{ day(key.expires_at) }}.
                  <template v-if="key.limit_micro !== null && key.used_micro !== null">
                    Spent {{ dollars(key.used_micro) }} of {{ dollars(key.limit_micro) }}.
                  </template>
                  {{ key.used_at ? `Last used on ${day(key.used_at)}.` : 'Never used.' }}
                </p>
                <p class="text-sm text-muted">
                  Its conversations are named <span class="font-mono">key-{{ key.id }}-…</span>
                </p>
              </div>
              <UButton
                :aria-label="`Change the limit of ${key.name}`"
                color="neutral"
                variant="subtle"
                :disabled="busy"
                @click="chooseLimit(key)"
              >
                Change limit
              </UButton>
              <UButton
                :aria-label="`Notifications of ${key.name}`"
                color="neutral"
                variant="subtle"
                :disabled="busy"
                @click="chosen = { id: key.id, act: 'notify' }"
              >
                Notifications
              </UButton>
              <UButton
                :aria-label="`Revoke ${key.name}`"
                color="error"
                variant="subtle"
                :disabled="busy"
                @click="chosen = { id: key.id, act: 'revoke' }"
              >
                Revoke
              </UButton>
            </div>
            <form
              v-if="chosen?.id === key.id && chosen.act === 'limit'"
              class="flex gap-2"
              @submit.prevent="setLimit(key.id)"
            >
              <UInput
                v-model="newLimit"
                type="number"
                step="any"
                aria-label="New limit in dollars"
              />
              <UButton type="submit" :disabled="busy || microdollars(newLimit) === undefined">
                Save limit
              </UButton>
              <UButton color="neutral" variant="ghost" @click="chosen = undefined">Cancel</UButton>
            </form>
            <KeyNotifications
              v-if="chosen?.id === key.id && chosen.act === 'notify'"
              :key-id="key.id"
              :name="key.name"
            />
            <div v-if="chosen?.id === key.id && chosen.act === 'revoke'" class="flex gap-2">
              <p class="grow">The program stops at once, and the key cannot come back.</p>
              <UButton color="error" :disabled="busy" @click="revoke(key.id)">
                Revoke for good
              </UButton>
              <UButton color="neutral" variant="ghost" @click="chosen = undefined">Cancel</UButton>
            </div>
          </li>
        </ul>
      </section>

      <section class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">New key</h2>
        <form class="grid max-w-xl gap-3" @submit.prevent="create">
          <UFormField label="Name" help="For you, to tell your keys apart.">
            <UInput v-model="name" class="w-full" placeholder="Nightly report" />
          </UFormField>
          <UFormField label="Team" help="Empty: your own agent. Otherwise the agent of this team.">
            <UInput v-model="team" class="w-full" placeholder="ops" />
          </UFormField>
          <UFormField label="Written agent" help="Empty: the usual agent. Otherwise scope/name.">
            <UInput v-model="agent" class="w-full" placeholder="team/ops/on-call" />
          </UFormField>
          <UFormField label="Days that it works" help="At most 366.">
            <UInput v-model="days" type="number" class="w-full" />
          </UFormField>
          <UFormField label="Limit in dollars" help="For everything that the program asks.">
            <UInput v-model="limit" type="number" step="any" class="w-full" />
          </UFormField>
          <div>
            <UButton type="submit" :loading="busy" :disabled="!valid">Make the key</UButton>
          </div>
        </form>
      </section>
    </div>
  </SignedIn>
</template>
