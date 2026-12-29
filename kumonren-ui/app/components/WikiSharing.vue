<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { paths } from '~/types/api'

type Sharing = paths['/api/v1/wiki/sharing']
type Read = Sharing['get']['responses'][200]['content']['application/json']
type Change = Sharing['put']['requestBody']['content']['application/json']

const props = defineProps<{ page?: string }>()
const emit = defineEmits<{ changed: [] }>()
const { settings } = useWiki()
const api = useHub()
const sharing = shallowRef<Read>()
const problem = shallowRef<() => string>()
const busy = ref(false)
const team = ref<string>()
const project = ref('')
const review = ref(false)
let reading = 0

const links = computed(() => {
  const all = sharing.value?.links ?? []
  return props.page ? all.filter((one) => one.page === props.page) : all
})
const teams = computed(() => sharing.value?.teams ?? [])
const teamNames = computed(() => teams.value.map((one) => one.team))
const selected = computed(() => teams.value.find((one) => one.team === team.value))
const ready = computed(() => {
  const link = links.value[0]
  return (
    selected.value &&
    /^[a-z0-9-]{1,63}$/.test(project.value) &&
    (!link ||
      link.team !== team.value ||
      link.project !== project.value ||
      link.review !== review.value)
  )
})

async function load() {
  const now = ++reading
  const answer = await outcome(api.GET('/api/v1/wiki/sharing'))
  if (now !== reading) return
  sharing.value = answer.ok ? answer.data : undefined
  problem.value = answer.ok
    ? undefined
    : () => t('library.sharingFailed', { reason: problemText(answer) })
  const link = links.value[0]
  team.value = link
    ? teamNames.value.find((name) => name === link.team)
    : teamNames.value.length === 1
      ? teamNames.value[0]
      : undefined
  project.value = link?.project ?? ''
  review.value = link?.review ?? false
}

async function change(body: Change) {
  if (busy.value) return
  busy.value = true
  const done = await outcome(api.PUT('/api/v1/wiki/sharing', { body }))
  if (done.ok) {
    emit('changed')
    await load()
  } else problem.value = () => problemText(done)
  busy.value = false
}

function save() {
  if (!props.page || !team.value || !ready.value) return
  return change({
    action: 'link',
    page: props.page,
    team: team.value,
    project: project.value,
    review: review.value,
  })
}

useWhenSignedIn(load)
if (!props.page) {
  // The menu and the list may both read the same switches when the list opens.
  watch(
    () => {
      const read = settings.value
      if (!read) return
      return [
        read.installation.enabled,
        read.personal.enabled,
        ...read.teams.filter((one) => one.enabled).map((one) => one.team),
      ].join('\n')
    },
    (_, before) => {
      if (before !== undefined) return load()
    },
  )
}
</script>

<template>
  <PageSection v-if="problem || links.length || teams.length" :title="t('library.teamSharing')">
    <ErrorNote v-if="problem" :text="problem()" />
    <p v-if="!page && !links.length" class="text-sm">
      {{ t('library.sharingHelp') }}
    </p>
    <div v-for="link in links" :key="link.page" class="space-y-2 border-t border-default pt-3">
      <h3 class="font-semibold wrap-anywhere">
        {{ t('library.linkedProject', { team: link.team, project: link.project }) }}
      </h3>
      <div class="flex flex-wrap items-center gap-3 text-sm">
        <span>{{ link.review ? t('library.confirmation') : t('library.autoPublish') }}</span>
        <NuxtLink
          v-if="!page && settings?.personal.enabled && settings.installation.enabled"
          :to="`/wiki/${encodeURIComponent(link.page)}`"
          class="text-primary underline"
        >
          {{ t('library.openMine') }}
        </NuxtLink>
        <UButton
          color="neutral"
          variant="outline"
          :disabled="busy"
          @click="change({ action: 'unlink', page: link.page })"
        >
          {{ t('library.unlink') }}
        </UButton>
      </div>
      <p v-if="!link.facts.length" class="text-muted">{{ t('library.noFacts') }}</p>
      <ul v-else class="space-y-2">
        <li v-for="fact in link.facts" :key="fact.id" class="flex flex-wrap items-center gap-2">
          <span class="wrap-anywhere">{{ fact.field }}: {{ fact.value }}</span>
          <span class="text-sm text-muted">{{
            fact.published ? t('library.factPublished') : t('library.pending')
          }}</span>
          <UButton
            v-if="!fact.published && teamNames.includes(link.team)"
            :disabled="busy"
            @click="change({ action: 'confirm', id: fact.id })"
          >
            {{ t('library.confirm') }}
          </UButton>
          <UButton
            color="neutral"
            variant="outline"
            :disabled="busy"
            @click="change({ action: 'revoke', id: fact.id })"
          >
            {{ t('library.revoke') }}
          </UButton>
        </li>
      </ul>
    </div>
    <UButton
      v-if="problem || links.length"
      color="neutral"
      variant="link"
      :disabled="busy"
      @click="load"
    >
      {{ t('library.refreshSharing') }}
    </UButton>
    <form v-if="page && teams.length" class="max-w-prose space-y-3" @submit.prevent="save">
      <p>
        {{ t('library.linkHelp') }}
      </p>
      <div class="flex flex-wrap gap-3">
        <UFormField :label="t('library.team')">
          <USelect
            v-model="team"
            :items="teamNames"
            :placeholder="t('library.chooseTeam')"
            :disabled="busy"
          />
        </UFormField>
        <UFormField :label="t('library.teamProject')" :help="t('library.projectHelp')">
          <UInput
            v-model="project"
            :aria-label="t('library.teamProject')"
            :maxlength="63"
            :disabled="busy"
          />
        </UFormField>
      </div>
      <p v-if="selected?.guidance" class="text-sm wrap-anywhere whitespace-pre-wrap">
        {{ t('library.teamGuidance', { guidance: selected.guidance }) }}
      </p>
      <USwitch v-model="review" :label="t('library.requireConfirmation')" :disabled="busy" />
      <UButton type="submit" :disabled="busy || !ready">
        {{ links.length ? t('library.updateLink') : t('library.linkProject') }}
      </UButton>
    </form>
    <template v-if="!page">
      <template v-for="one in teams" :key="one.team">
        <WikiGuidance
          v-if="one.may_change"
          :team="one"
          :busy="busy"
          @save="change({ action: 'guide', team: one.team, guidance: $event })"
        />
      </template>
    </template>
  </PageSection>
</template>
