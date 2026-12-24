<script setup lang="ts">
import type { components } from '~/types/api'

type Key = components['schemas']['Key']

const api = useHubApi()
const keys = ref<Key[]>()
/** Of teams and of other people. */
const managed = ref<Key[]>([])
const makesTeamKeys = ref(false)
const away = ref(true)
const problem = ref('')
const busy = ref(false)

const name = ref('')
const team = ref('')
const ofTeam = ref(false)
const agent = ref('')
const days = ref('90')
const limit = ref('5')

/** The new key. Its secret is nowhere else, so it stays until the page is left. */
const made = ref<{ name: string; secret: string; team: string }>()
const copied = ref(false)

// A try whose answer was lost is sent again with the same key, so it makes one key.
let attempt = crypto.randomUUID()
watch([name, team, ofTeam, agent, days, limit], () => (attempt = crypto.randomUUID()))

const valid = computed(() => {
  const count = Number(days.value)
  return (
    name.value.trim() !== '' &&
    (!ofTeam.value || team.value.trim() !== '') &&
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

async function load() {
  const { data, error, response } = await api.GET('/api/v1/keys')
  if (data) {
    keys.value = data.keys
    managed.value = data.managed
    makesTeamKeys.value = data.makes_team_keys
    away.value = data.works_while_away
  } else problem.value = problemText(error, response.status)
}

/** One change at a time, and whether it was made. The list is read again either way. */
async function change(send: () => Promise<{ error?: unknown; response: Response }>) {
  busy.value = true
  problem.value = ''
  const { error, response } = await send()
  if (!response.ok) problem.value = problemText(error, response.status)
  await load()
  busy.value = false
  return response.ok
}

function create() {
  const limitMicro = microdollars(limit.value)
  if (limitMicro === undefined) return
  const wanted = {
    name: name.value.trim(),
    agent: agent.value.trim() || null,
    days: Number(days.value),
    limit_micro: limitMicro,
  }
  const asked = team.value.trim()
  const header = { 'idempotency-key': attempt }
  return change(async () => {
    const answer = ofTeam.value
      ? await api.POST('/api/v1/teams/{team}/keys', {
          params: { header, path: { team: asked } },
          body: wanted,
        })
      : await api.POST('/api/v1/keys', {
          params: { header },
          body: { ...wanted, team: asked || null },
        })
    if (answer.data) {
      made.value = { name: wanted.name, secret: answer.data.secret, team: asked }
      copied.value = false
      name.value = ''
      attempt = crypto.randomUUID()
    }
    return answer
  })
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
          <KeyItem
            v-for="entry in keys"
            :key="entry.id"
            :entry="entry"
            :busy="busy"
            limitable
            :change="change"
          />
        </ul>
      </section>

      <section v-if="managed.length" class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">Keys that you manage</h2>
        <p>
          A lead of a team answers what the agent asks a program with a key of that team, and opens
          its conversations by their names.
        </p>
        <ul class="space-y-3">
          <KeyItem
            v-for="entry in managed"
            :key="entry.id"
            :entry="entry"
            :busy="busy"
            :limitable="makesTeamKeys && entry.owner.startsWith('team/')"
            :change="change"
            managed
          />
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
          <UCheckbox
            v-if="makesTeamKeys"
            :model-value="ofTeam"
            label="The key belongs to the team"
            description="It goes on whoever leaves, and a lead of the team answers for it."
            @update:model-value="ofTeam = $event === true"
          />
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
