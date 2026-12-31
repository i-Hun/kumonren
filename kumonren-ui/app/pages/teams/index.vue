<script setup lang="ts">
import { t } from '~/utils/i18n'
import { teamPath } from '~/utils/teamSpace'
import type { paths } from '~/types/api'

type Teams = paths['/api/v1/teams']['get']['responses'][200]['content']['application/json']

const api = useHub()
const session = useSessionStore()
/** An operator and an auditor see every team and manage none. */
const everyTeam = computed(() => session.operator || session.auditor)
const { refresh } = useTeamProfiles()
const managed = ref<Teams | null>(null)
const team = ref('')
const made = ref('')
const problem = shallowRef<() => string>()
const busy = ref(false)
const isTeamName = (name: string) => /^[a-z0-9-]{1,63}$/.test(name)

async function load() {
  const read = await outcome(api.GET('/api/v1/teams'))
  if (read.ok) {
    managed.value = read.data
    problem.value = undefined
  } else problem.value = () => problemText(read)
}

async function show() {
  const name = team.value.trim()
  if (isTeamName(name)) await navigateTo(teamPath(name, 'board'))
}

async function create() {
  if (busy.value) return
  busy.value = true
  problem.value = undefined
  const done = await outcome(api.POST('/api/v1/teams', { body: { team: made.value.trim() } }))
  if (done.ok) {
    made.value = ''
    await Promise.all([load(), refresh()])
  } else problem.value = () => problemText(done)
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('boards.teams')">
    <ErrorNote v-if="problem" :text="problem()" />
    <PageSection v-if="managed" :title="everyTeam ? t('boards.allTeams') : t('boards.managed')">
      <p v-if="!managed.teams.length">
        {{ everyTeam ? t('boards.noTeamsYet') : t('boards.noTeams') }}
      </p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <li
          v-for="name in managed.teams"
          :key="name"
          class="flex flex-wrap items-center gap-3 py-2 text-sm"
        >
          <FaceMark :name="t('boards.teamName', { team: name })" size="sm" />
          <ULink :to="teamPath(name)" class="mr-auto font-semibold wrap-anywhere">{{ name }}</ULink>
          <ULink :to="teamPath(name, 'members')">{{ t('shell.teamMembers') }}</ULink>
          <ULink :to="teamPath(name, 'board')">{{ t('boards.boardOf', { team: name }) }}</ULink>
        </li>
      </ul>
    </PageSection>
    <PageSection v-if="managed?.may_create" :title="t('boards.newTeam')">
      <form class="flex gap-2" @submit.prevent="create">
        <UInput
          v-model="made"
          :aria-label="t('boards.newTeamName')"
          :placeholder="t('boards.name')"
        />
        <UButton type="submit" :loading="busy" :disabled="!isTeamName(made.trim())">
          {{ t('boards.createTeam') }}
        </UButton>
      </form>
    </PageSection>
    <SandboxHosts v-if="managed && (managed.may_create || everyTeam)" :teams="managed.teams" />
    <PageSection :title="t('boards.teamBoard')">
      <form class="flex gap-2" @submit.prevent="show">
        <UInput
          v-model="team"
          :aria-label="t('boards.teamField')"
          :placeholder="t('boards.name')"
        />
        <UButton
          type="submit"
          color="neutral"
          variant="outline"
          :disabled="!isTeamName(team.trim())"
          >{{ t('boards.openBoard') }}</UButton
        >
      </form>
      <p class="text-sm text-muted">{{ t('boards.teamNameRules') }}</p>
    </PageSection>
  </ScrollPage>
</template>
