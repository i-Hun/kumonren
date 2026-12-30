<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'
import type { Failure, Outcome } from '~/utils/outcome'

type Key = components['schemas']['Key']

const api = useHub()
const keys = ref<Key[]>()
/** Of teams and of other people. */
const managed = ref<Key[]>([])
/** The other keys, which an auditor only sees. */
const reviewed = ref<Key[]>([])
const makesTeamKeys = ref(false)
const away = ref(true)
const problem = shallowRef<Failure | 'copy'>()
const busy = ref(false)

const name = ref('')
const team = ref('')
const ofTeam = ref(false)
const none = 'none'
const agent = ref(none)
const scope = computed(() => team.value.trim() || null)
const { invokable, problem: agentProblem, reload } = useWrittenAgents(() => scope.value)
const options = computed(() => [
  { label: t('library.noAgent'), value: none },
  ...invokable.value.map(({ agent }) => ({ label: agent, value: agent })),
])
const validAgent = computed(
  () => agent.value === none || invokable.value.some((one) => one.agent === agent.value),
)
watch([scope, ofTeam], () => {
  agent.value = none
})
const days = ref('90')
const limit = ref('5')

/** The new key. Its secret is nowhere else, so it stays until the page is left. */
const made = ref<{ name: string; secret: string; team: string }>()
const copied = ref(false)

// A try whose answer was lost is sent again with the same id, so it makes one key.
const tries = retryKeys()

const valid = computed(() => {
  const count = Number(days.value)
  return (
    name.value.trim() !== '' &&
    validAgent.value &&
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
    '  -H "authorization: Bearer $KUMONREN_KEY" \\',
    '  -H "idempotency-key: 1" \\',
    '  -H "content-type: application/json" \\',
    `  -d '{"text": "Hello"}'`,
  ].join('\n')
})

async function load() {
  const read = await outcome(api.GET('/api/v1/keys'))
  if (read.ok) {
    keys.value = read.data.keys
    managed.value = read.data.managed
    reviewed.value = read.data.reviewed
    makesTeamKeys.value = read.data.makes_team_keys
    away.value = read.data.works_while_away
  } else problem.value = read
}

/** One change at a time, and whether it was made. The list is read again either way. */
async function change(send: () => Promise<Outcome<unknown>>): Promise<boolean> {
  busy.value = true
  problem.value = undefined
  const done = await send()
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
  return done.ok
}

function create() {
  if (!valid.value || busy.value) return
  const limitMicro = microdollars(limit.value)
  if (limitMicro === undefined) return
  const wanted = {
    name: name.value.trim(),
    agent: agent.value === none ? null : agent.value,
    days: Number(days.value),
    limit_micro: limitMicro,
  }
  const asked = team.value.trim()
  const press = { ...wanted, team: asked, ofTeam: ofTeam.value }
  const header = { 'idempotency-key': tries.of(press) }
  return change(async () => {
    const answer = ofTeam.value
      ? await outcome(
          api.POST('/api/v1/teams/{team}/keys', {
            params: { header, path: { team: asked } },
            body: wanted,
          }),
        )
      : await outcome(
          api.POST('/api/v1/keys', {
            params: { header },
            body: { ...wanted, team: asked || null },
          }),
        )
    tries.answered(press, answer.ok ? 200 : answer.status)
    if (!answer.ok && answer.code === 'unknown_agent') reload()
    if (answer.ok) {
      made.value = { name: wanted.name, secret: answer.data.secret, team: asked }
      copied.value = false
      name.value = ''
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
    problem.value = 'copy'
  }
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('admin.keys')">
    <section class="space-y-3">
      <p class="max-w-prose">
        {{ t('admin.keysHint') }}
      </p>
      <p v-if="!away" role="status">
        {{ t('admin.keysAway') }}
        <ULink to="/background" external>{{ t('admin.change') }}</ULink>
      </p>
      <ErrorNote
        v-if="problem"
        :text="problem === 'copy' ? t('admin.copyFailed') : problemText(problem)"
      />
    </section>

    <PageSection v-if="made" :aria-label="t('admin.createdKey')" :title="made.name">
      <p>{{ t('admin.copyKey') }}</p>
      <div class="flex gap-2">
        <UInput
          :model-value="made.secret"
          readonly
          :aria-label="t('admin.secret')"
          class="grow font-mono"
        />
        <UButton icon="i-lucide-copy" @click="copy">{{
          copied ? t('admin.copied') : t('admin.copy')
        }}</UButton>
      </div>
      <pre
        class="overflow-x-auto rounded-md bg-elevated p-3 font-mono text-xs"
      ><code>{{ example }}</code></pre>
    </PageSection>

    <PageSection :title="t('admin.yourKeys')">
      <p v-if="keys && !keys.length">{{ t('admin.noKeys') }}</p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <KeyItem
          v-for="entry in keys"
          :key="entry.id"
          :entry="entry"
          :busy="busy"
          changeable
          :change="change"
        />
      </ul>
    </PageSection>

    <PageSection v-if="managed.length" :title="t('admin.managedKeys')">
      <p>{{ t('admin.managedHint') }} <span class="font-mono">/t/team/key-…</span></p>
      <ul class="divide-y divide-default border-y border-default">
        <KeyItem
          v-for="entry in managed"
          :key="entry.id"
          :entry="entry"
          :busy="busy"
          :changeable="makesTeamKeys && entry.owner.startsWith('team/')"
          :change="change"
          managed
        />
      </ul>
    </PageSection>

    <PageSection v-if="reviewed.length" :title="t('admin.otherKeys')">
      <ul class="divide-y divide-default border-y border-default">
        <KeyItem
          v-for="entry in reviewed"
          :key="entry.id"
          :entry="entry"
          :busy="busy"
          :changeable="false"
          :change="change"
          managed
          readonly
        />
      </ul>
    </PageSection>

    <PageSection :title="t('admin.notify')">
      <KeyNotifications :name="t('admin.conversations')" />
    </PageSection>

    <PageSection :title="t('admin.newKey')">
      <form class="grid max-w-xl gap-5" @submit.prevent="create">
        <UFormField :label="t('admin.name')" :help="t('admin.keyName')">
          <UInput v-model="name" class="w-full" :placeholder="t('admin.nightly')" />
        </UFormField>
        <UFormField :label="t('admin.team')" :help="t('admin.keyTeam')">
          <UInput v-model="team" class="w-full" :placeholder="t('admin.teamExample')" />
        </UFormField>
        <UCheckbox
          v-if="makesTeamKeys"
          :model-value="ofTeam"
          :label="t('admin.teamKey')"
          :description="t('admin.teamKeyHint')"
          @update:model-value="ofTeam = $event === true"
        />
        <UFormField :label="t('admin.writtenAgent')" :help="t('admin.writtenHint')">
          <USelect
            v-model="agent"
            :items="options"
            class="w-full"
            :aria-label="t('admin.writtenAgent')"
            :placeholder="validAgent ? undefined : t('admin.chooseAnotherAgent')"
            :disabled="busy"
          />
          <ErrorNote
            v-if="agentProblem"
            :text="agentProblem"
            :actions="[{ label: t('library.readAgain'), onClick: reload }]"
          />
        </UFormField>
        <UFormField :label="t('admin.days')" :help="t('admin.daysHint')">
          <UInput v-model="days" type="number" class="w-full" />
        </UFormField>
        <UFormField :label="t('admin.limit')" :help="t('admin.limitHint')">
          <UInput v-model="limit" inputmode="decimal" class="w-full" />
        </UFormField>
        <div>
          <UButton type="submit" :loading="busy" :disabled="!valid">{{
            t('admin.makeKey')
          }}</UButton>
        </div>
      </form>
    </PageSection>
  </ScrollPage>
</template>
