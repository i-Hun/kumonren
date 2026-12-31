<script setup lang="ts">
import { takeReturnAddress } from '~/utils/returnAddress'
import { explicitTeam, rememberedTeam, rememberTeam, teamPath } from '~/utils/teamSpace'
import { en, ru } from '@nuxt/ui/locale'
import { interfaceLocale, language, t } from '~/utils/i18n'

useHead({ htmlAttrs: { lang: interfaceLocale } })

const session = useSessionStore()
const router = useRouter()
const failure = useSignInFailure()
const { profiles, load: loadTeamProfiles } = useTeamProfiles()
const team = computed(() => explicitTeam(router.currentRoute.value))

onMounted(() =>
  router.currentRoute.value.query.signin === 'terminal' ? session.choose() : session.load(),
)

watch([team, profiles], ([slug, teams]) => {
  const person = session.person?.id
  if (person && slug && teams.some((profile) => profile.slug === slug)) rememberTeam(person, slug)
})

watch(
  () => session.status,
  async (status, _, onCleanup) => {
    if (status !== 'in') return
    const entry = router.currentRoute.value
    const address = takeReturnAddress(entry.path)
    // A previous session can still be live after a failed sign-in.
    if (entry.fullPath !== '/' || failure.value) return
    if (address && address !== '/') {
      await router.replace(address)
      return
    }
    const person = session.person?.id
    const kept = person && rememberedTeam(person)
    if (!kept) return
    // Use the preference only on entry, and only if this person still belongs to the team.
    let current = true
    onCleanup(() => (current = false))
    await loadTeamProfiles()
    if (
      current &&
      router.currentRoute.value === entry &&
      session.person?.id === person &&
      rememberedTeam(person) === kept &&
      profiles.value.some(({ slug }) => slug === kept)
    ) {
      await router.replace(teamPath(kept))
    }
  },
)
</script>

<template>
  <UApp :locale="language() === 'ru' ? ru : en">
    <!-- Out of sight while the person signs in again; the address stays too. -->
    <div v-if="session.pagesOf" v-show="session.status === 'in'" :key="session.pagesOf">
      <NuxtLayout>
        <NuxtPage />
      </NuxtLayout>
    </div>
    <SignIn v-if="session.status === 'out'" />
    <LoneSheet v-else-if="session.status !== 'in'">
      <ErrorNote v-if="failure" :text="failure" />
      <ErrorNote
        v-if="session.status === 'unreachable'"
        :title="t('shell.unreachable')"
        :text="session.problem ?? undefined"
        :actions="[{ label: t('shell.retry'), onClick: () => void session.load() }]"
      />
      <p v-else role="status" class="text-muted">{{ t('shell.loading') }}</p>
    </LoneSheet>
  </UApp>
</template>
