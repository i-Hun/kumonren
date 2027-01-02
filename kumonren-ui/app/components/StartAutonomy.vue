<script setup lang="ts">
import { modeWithChanges, type AutonomySettings } from '~/utils/autonomy'
import { t } from '~/utils/i18n'

/**
 * What the agent of the next conversation will ask about: in a personal one the
 * settings of the person decide, inside the level of the installation; for a
 * team the level alone.
 */
const { level, team } = defineProps<{
  level: 'full' | 'critical' | 'reversible' | 'read'
  team: string | null
}>()

const api = useHub()
const mine = shallowRef<AutonomySettings>()
const failed = ref(false)

async function load() {
  if (team !== null) return
  const answer = await outcome(api.GET('/api/v1/autonomy'))
  mine.value = answer.ok ? answer.data : undefined
  failed.value = !answer.ok
}
watch(
  () => team,
  () => {
    if (!mine.value) void load()
  },
)
useWhenSignedIn(load)

const ofTeam = computed(
  () =>
    ({
      full: t('chat.autonomyFull'),
      critical: t('chat.autonomyCritical'),
      reversible: t('chat.autonomyReversible'),
      read: t('chat.autonomyRead'),
    })[level],
)
const said = computed(() => {
  if (!mine.value) return failed.value ? t('autonomy.notRead') : ''
  const { mode, changes, aspects, tools } = mine.value
  const asks = aspects.filter((aspect) => aspect.value === 'ask')
  const about = [
    ...asks
      .filter((aspect) => aspect.group !== 'cards')
      .map((aspect) => t(`autonomy.aspects.${aspect.id}.title`)),
    ...(asks.some((aspect) => aspect.group === 'cards') ? [t('autonomy.groups.cards.title')] : []),
    ...tools.filter((one) => one.value === 'ask').map((one) => one.tool),
  ]
  const name = modeWithChanges(mode, changes)
  return about.length
    ? t('autonomy.asksAbout', { mode: name, about: about.join('; ') })
    : t('autonomy.asksNothing', { mode: name })
})
</script>

<template>
  <p v-if="team !== null" class="text-muted">{{ ofTeam }}</p>
  <p v-else-if="said" class="wrap-anywhere text-muted">
    {{ said }} <ULink to="/autonomy">{{ t('autonomy.whenItAsks') }}</ULink>
  </p>
</template>
