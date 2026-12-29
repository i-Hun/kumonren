<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

const api = useHub()
const session = useSessionStore()
const scopes = shallowRef<{ scope: string; may_edit: boolean }[]>([])
const scope = ref('')
const problem = shallowRef<Failure>()
const asked = String(useRoute().query.scope ?? '')
/** Grows when a run changed what is archived. */
const revision = ref(0)

const mayEdit = computed(
  () => scopes.value.find((one) => one.scope === scope.value)?.may_edit ?? false,
)
const items = computed(() =>
  scopes.value.map((one) => ({ value: one.scope, label: ownerLabel(one.scope) })),
)

function ownerLabel(owner: string) {
  if (owner === `personal/${session.person?.id}`) return t('curator.own')
  if (owner.startsWith('team/')) return t('chat.team', { team: owner.slice('team/'.length) })
  if (owner === 'company') return t('curator.company')
  if (owner === 'installation') return t('curator.installation')
  return owner
}

async function load() {
  problem.value = undefined
  const read = await outcome(api.GET('/api/v1/skill-curator/scopes'))
  if (!read.ok) {
    problem.value = read
    return
  }
  scopes.value = read.data.scopes
  const known = (wanted: string) => scopes.value.some((one) => one.scope === wanted)
  const first = [scope.value, asked, `personal/${session.person?.id}`].find(known)
  scope.value = first ?? scopes.value[0]?.scope ?? ''
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('curator.title')">
    <section class="space-y-3">
      <p class="max-w-prose">{{ t('curator.intro') }}</p>
      <ULink to="/skills" class="text-sm">{{ t('library.backSkills') }}</ULink>
      <ErrorNote
        v-if="problem"
        :text="problemText(problem)"
        :actions="[{ label: t('chat.readAgain'), onClick: load }]"
      />
      <USelect
        v-if="scope"
        v-model="scope"
        :items="items"
        :aria-label="t('curator.owner')"
        class="block w-full sm:w-64"
      />
    </section>
    <template v-if="scope">
      <CuratorSettings :key="scope" :scope="scope" />
      <!-- The installation has no skills of its own. -->
      <template v-if="scope !== 'installation'">
        <CuratorRuns
          :key="`runs ${scope}`"
          :scope="scope"
          :may-edit="mayEdit"
          @changed="revision++"
        />
        <CuratorArchive
          :key="`archive ${scope}`"
          :scope="scope"
          :may-edit="mayEdit"
          :revision="revision"
        />
      </template>
    </template>
  </ScrollPage>
</template>
