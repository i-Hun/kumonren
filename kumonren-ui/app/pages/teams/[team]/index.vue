<script setup lang="ts">
import type { paths } from '~/types/api'

type Roster =
  paths['/api/v1/teams/{team}/members']['get']['responses'][200]['content']['application/json']
type Role = 'member' | 'lead'

const team = String(useRoute().params.team)
const api = useHub()
const roster = ref<Roster | null>(null)
const added = ref('')
const addedRole = ref<Role>('member')
const problem = ref('')
const busy = ref(false)

const roles: { value: Role; label: string }[] = [
  { value: 'member', label: 'Member' },
  { value: 'lead', label: 'Lead' },
]
const candidates = computed(() =>
  (roster.value?.candidates ?? []).map((one) => ({ value: one.id, label: one.name })),
)

async function load() {
  const read = await outcome(
    api.GET('/api/v1/teams/{team}/members', { params: { path: { team } } }),
  )
  if (read.ok) {
    roster.value = read.data
    // Who can no longer be added is not left as the choice.
    if (!read.data.candidates.some((one) => one.id === added.value)) added.value = ''
  } else {
    roster.value = null
    problem.value = problemText(read)
  }
}

/** `seen` is the change of this person that the page shows. */
async function put(personId: string, role: Role | null, seen: number) {
  if (busy.value) return
  busy.value = true
  problem.value = ''
  const done = await outcome(
    api.PUT('/api/v1/teams/{team}/members/{person_id}', {
      params: { path: { team, person_id: personId } },
      body: { role, seen },
    }),
  )
  if (done.ok) added.value = ''
  else problem.value = problemText(done)
  await load()
  busy.value = false
}

async function add() {
  const one = roster.value?.candidates.find((candidate) => candidate.id === added.value)
  if (one) await put(one.id, addedRole.value, one.seen)
}

useWhenSignedIn(() => {
  problem.value = ''
  return load()
})
</script>

<template>
  <ScrollPage :title="`Team ${team}`">
    <p class="flex gap-3">
      <ULink to="/teams">All teams</ULink>
      <ULink :to="`/teams/${team}/board`">Board</ULink>
    </p>
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <template v-if="roster">
      <section class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">Members</h2>
        <p v-if="!roster.members.length">Nobody is in this team.</p>
        <ul v-else class="space-y-2">
          <li v-for="member in roster.members" :key="member.id" class="flex items-center gap-2">
            <span class="grow">{{ member.name }}</span>
            <USelect
              :model-value="member.role"
              :items="roles"
              :disabled="busy"
              :aria-label="`Role of ${member.name}`"
              class="w-32"
              @update:model-value="put(member.id, $event as Role, member.seen)"
            />
            <UButton
              color="neutral"
              variant="subtle"
              :disabled="busy"
              :aria-label="`Remove ${member.name}`"
              @click="put(member.id, null, member.seen)"
            >
              Remove
            </UButton>
          </li>
        </ul>
      </section>
      <section class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">Add a person</h2>
        <p v-if="!candidates.length">There is nobody to add.</p>
        <form v-else class="flex flex-wrap gap-2" @submit.prevent="add">
          <USelect v-model="added" :items="candidates" aria-label="Person" class="min-w-48" />
          <USelect v-model="addedRole" :items="roles" aria-label="Role" class="w-32" />
          <UButton type="submit" :loading="busy" :disabled="!added">Add</UButton>
        </form>
      </section>
      <SandboxHosts :team="team" />
      <section class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">History</h2>
        <p v-if="!roster.history.length">No role has changed yet.</p>
        <ul v-else class="space-y-1 text-sm">
          <li v-for="(change, index) in roster.history" :key="index">
            <time :datetime="change.at">{{ change.at }}</time>
            : {{ change.by }}
            {{
              change.role ? `made ${change.member} a ${change.role}` : `removed ${change.member}`
            }}
          </li>
        </ul>
      </section>
    </template>
  </ScrollPage>
</template>
