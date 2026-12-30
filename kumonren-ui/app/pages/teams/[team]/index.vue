<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { paths } from '~/types/api'

type Roster =
  paths['/api/v1/teams/{team}/members']['get']['responses'][200]['content']['application/json']
type Role = 'member' | 'lead'

const team = String(useRoute().params.team)
const api = useHub()
const roster = ref<Roster | null>(null)
const added = ref('')
const addedRole = ref<Role>('member')
const problem = shallowRef<() => string>()
const busy = ref(false)

const roles = computed<{ value: Role; label: string }[]>(() => [
  { value: 'member', label: t('boards.member') },
  { value: 'lead', label: t('boards.lead') },
])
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
    problem.value = () => problemText(read)
  }
}

/** `seen` is the change of this person that the page shows. */
async function put(personId: string, role: Role | null, seen: number) {
  if (busy.value) return
  busy.value = true
  problem.value = undefined
  const done = await outcome(
    api.PUT('/api/v1/teams/{team}/members/{person_id}', {
      params: { path: { team, person_id: personId } },
      body: { role, seen },
    }),
  )
  if (done.ok) added.value = ''
  else problem.value = () => problemText(done)
  await load()
  busy.value = false
}

async function add() {
  const one = roster.value?.candidates.find((candidate) => candidate.id === added.value)
  if (one) await put(one.id, addedRole.value, one.seen)
}

useWhenSignedIn(() => {
  problem.value = undefined
  return load()
})
</script>

<template>
  <ScrollPage :title="t('boards.teamName', { team })">
    <p class="flex gap-3">
      <ULink to="/teams">{{ t('boards.allTeams') }}</ULink>
      <ULink :to="`/teams/${team}/board`">{{ t('boards.board') }}</ULink>
      <ULink v-if="roster" :to="{ path: '/audit', query: { team } }">{{
        t('boards.actionLog')
      }}</ULink>
    </p>
    <ErrorNote v-if="problem" :text="problem()" />
    <template v-if="roster">
      <PageSection :title="t('boards.members')">
        <p v-if="!roster.members.length">{{ t('boards.noMembers') }}</p>
        <ul v-else class="divide-y divide-default border-y border-default">
          <li
            v-for="member in roster.members"
            :key="member.id"
            class="flex items-center gap-3 py-2 text-sm"
          >
            <FaceMark :name="member.name" size="sm" />
            <span class="min-w-0 grow font-semibold wrap-anywhere text-highlighted">{{
              member.name
            }}</span>
            <span v-if="!roster.may_change">{{
              member.role === 'lead' ? t('boards.lead') : t('boards.member')
            }}</span>
            <USelect
              v-if="roster.may_change"
              :model-value="member.role"
              :items="roles"
              :disabled="busy"
              :aria-label="t('boards.roleOf', { name: member.name })"
              class="w-32"
              @update:model-value="put(member.id, $event as Role, member.seen)"
            />
            <UButton
              v-if="roster.may_change"
              color="neutral"
              variant="outline"
              :disabled="busy"
              :aria-label="t('boards.removeMember', { name: member.name })"
              @click="put(member.id, null, member.seen)"
            >
              {{ t('boards.remove') }}
            </UButton>
          </li>
        </ul>
      </PageSection>
      <PageSection v-if="roster.may_change" :title="t('boards.addPerson')">
        <p v-if="!candidates.length">{{ t('boards.noCandidates') }}</p>
        <form v-else class="flex flex-wrap gap-2" @submit.prevent="add">
          <USelect
            v-model="added"
            :items="candidates"
            :aria-label="t('boards.person')"
            class="min-w-48"
          />
          <USelect v-model="addedRole" :items="roles" :aria-label="t('boards.role')" class="w-32" />
          <UButton type="submit" :loading="busy" :disabled="!added">{{ t('boards.add') }}</UButton>
        </form>
      </PageSection>
      <SandboxHosts :team="team" />
      <PageSection :title="t('boards.history')">
        <p v-if="!roster.history.length">{{ t('boards.noRoleChanges') }}</p>
        <ul v-else class="divide-y divide-default border-y border-default text-sm">
          <li v-for="(change, index) in roster.history" :key="index" class="py-2">
            <time :datetime="change.at">{{ dateTime(change.at) }}</time>:
            {{
              change.role === 'lead'
                ? t('boards.madeLead', { by: change.by, member: change.member })
                : change.role === 'member'
                  ? t('boards.madeMember', { by: change.by, member: change.member })
                  : t('boards.removed', { by: change.by, member: change.member })
            }}
          </li>
        </ul>
      </PageSection>
    </template>
  </ScrollPage>
</template>
