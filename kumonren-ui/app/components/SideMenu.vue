<script setup lang="ts">
import { t, numberText } from '~/utils/i18n'
import {
  explicitTeam,
  rememberTeam,
  teamAvailability,
  teamMarkIcon,
  teamPath,
  teamWikiSettingsPath,
} from '~/utils/teamSpace'

interface MenuPage {
  label: string
  icon: string
  to: string
  open: boolean
  count?: number
  warns?: boolean
}

const session = useSessionStore()
const toast = useToast()
const router = useRouter()
const route = router.currentRoute
const { profiles, loaded, load: loadTeamProfiles } = useTeamProfiles()
useWhenSignedIn(loadTeamProfiles)
const explicit = computed(() => explicitTeam(route.value))
const space = computed(() => profiles.value.find(({ slug }) => slug === explicit.value))
// An explicit team URL must not point to Personal while its name and mark are loading.
const team = computed(() => (loaded.value ? space.value?.slug : explicit.value))
const spaceName = computed(() => space.value?.name ?? t('shell.personalSpace'))
const home = computed(() => (team.value ? teamPath(team.value) : '/'))
const newChat = computed(() => (team.value ? teamPath(team.value, 'conversations/new') : '/'))
const leaving = ref(false)
const agents = useAgents()
const { setup } = useSetup()
const { spend, load: loadSpend } = useSpend()
useWhenSignedIn(loadSpend)
const wiki = useWiki()
useWhenSignedIn(wiki.load)
// A limit may be near after the work that the person just watched.
watch(() => route.value.path, loadSpend)
// Only where there are others can a call wait for the yes of this person.
const { waiting, load: loadApprovals } = useApprovals()
const others = computed(() => !!agents.value?.company_sign_in)
watch(
  [others, () => route.value.path, () => session.person?.id],
  ([yes]) => {
    if (yes) void loadApprovals()
  },
  { immediate: true },
)

async function signOut() {
  leaving.value = true
  const ended = await session.signOut()
  leaving.value = false
  if (!ended.ok && ended.status !== 401) {
    toast.add({
      title: t('shell.stillSignedIn'),
      description: problemText(ended),
      color: 'error',
      icon: 'i-lucide-circle-alert',
    })
  }
}

async function chooseSpace(team?: string) {
  const person = session.person?.id
  if (!person) return
  rememberTeam(person, team)
  await router.push(team === undefined ? '/' : teamPath(team))
}

const choices = computed(() => [
  {
    type: 'checkbox' as const,
    label: t('shell.personalSpace'),
    icon: 'i-lucide-user-round',
    checked: !space.value,
    onSelect: () => void chooseSpace(),
  },
  ...profiles.value.map(({ slug, name, mark }) => ({
    type: 'checkbox' as const,
    label: name,
    icon: teamMarkIcon(mark),
    checked: space.value?.slug === slug,
    onSelect: () => void chooseSpace(slug),
  })),
])

const tabs = computed(() => {
  const slug = team.value
  const conversations = slug === undefined ? '/' : teamPath(slug, 'conversations')
  const board = slug === undefined ? '/board' : teamPath(slug, 'board')
  return [
    {
      label: t('shell.conversations'),
      icon: 'i-lucide-messages-square',
      to: conversations,
      open:
        slug === undefined
          ? route.value.path === '/' || route.value.path.startsWith('/c/')
          : route.value.path === conversations ||
            route.value.path.startsWith(`${conversations}/`) ||
            route.value.path.startsWith('/t/'),
    },
    {
      label: t(slug === undefined ? 'personalBoard.title' : 'shell.board'),
      icon: 'i-lucide-list-checks',
      to: board,
      open: route.value.path === board || route.value.path.startsWith(`${board}/`),
    },
  ]
})

const personalPages = computed<MenuPage[]>(() =>
  [
    { label: t('shell.agents'), icon: 'i-lucide-bot', to: '/agents' },
    { label: t('shell.skills'), icon: 'i-lucide-book-open', to: '/skills', exact: true },
    {
      label: t('shell.proposals'),
      icon: 'i-lucide-git-pull-request',
      to: '/proposals',
      exact: true,
    },
    ...(session.reviews
      ? [
          { label: t('shell.people'), icon: 'i-lucide-user-check', to: '/people', exact: true },
          // A lead of a team comes to it from the page of the team.
          { label: t('shell.audit'), icon: 'i-lucide-scroll-text', to: '/audit', exact: true },
          { label: t('shell.servers'), icon: 'i-lucide-server', to: '/mcp-servers', exact: true },
        ]
      : []),
    ...(session.administrator
      ? [
          { label: t('signIn.title'), icon: 'i-lucide-log-in', to: '/sign-in', exact: true },
          { label: t('providers.title'), icon: 'i-lucide-cloud', to: '/providers', exact: true },
        ]
      : []),
    ...(others.value || session.reviews
      ? [
          {
            label: t('shell.approvals'),
            icon: 'i-lucide-hand',
            to: '/approvals',
            exact: true,
            count: waiting.value?.length,
          },
        ]
      : []),
    { label: t('shell.teams'), icon: 'i-lucide-users', to: '/teams' },
    { label: t('shell.schedules'), icon: 'i-lucide-alarm-clock', to: '/schedules', exact: true },
    { label: t('shell.memory'), icon: 'i-lucide-brain', to: '/memory', exact: true },
    ...(wiki.shows.value
      ? [{ label: t('shell.wiki'), icon: 'i-lucide-library', to: '/wiki' }]
      : []),
    { label: t('shell.keys'), icon: 'i-lucide-key-round', to: '/keys', exact: true },
    { label: t('shell.machines'), icon: 'i-lucide-laptop', to: '/machines', exact: true },
    { label: t('shell.accounts'), icon: 'i-lucide-plug', to: '/connections', exact: true },
    {
      label: t('shell.instructions'),
      icon: 'i-lucide-notebook-pen',
      to: '/instructions',
      exact: true,
    },
    {
      label: t('autonomy.title'),
      icon: 'i-lucide-sliders-horizontal',
      to: '/autonomy',
      exact: true,
    },
    {
      label: t('modelPurposes.title'),
      icon: 'i-lucide-sliders-horizontal',
      to: '/models',
      exact: true,
    },
    ...(session.administrator && (setup.value || session.teamSetupAvailable)
      ? [
          {
            label: t(session.teamSetupAvailable ? 'setup.teamTitle' : 'setup.title'),
            icon: 'i-lucide-cable',
            to: '/setup',
            exact: true,
          },
        ]
      : []),
    {
      label: t('shell.spend'),
      icon: 'i-lucide-wallet',
      to: '/spend',
      exact: true,
      warns: !!spend.value?.warnings.length,
    },
    ...(agents.value?.mattermost
      ? [{ label: agents.value.chat ?? t('shell.chat'), icon: 'i-lucide-link', to: '/mattermost' }]
      : []),
    ...(agents.value?.company_sign_in
      ? [{ label: t('shell.background'), icon: 'i-lucide-moon', to: '/background' }]
      : []),
    { label: t('shell.appearance'), icon: 'i-lucide-palette', to: '/appearance', exact: true },
  ].map((page) => ({
    ...page,
    open:
      route.value.path === page.to || (!page.exact && route.value.path.startsWith(`${page.to}/`)),
  })),
)

const pages = computed<MenuPage[]>(() => {
  const slug = team.value
  if (slug === undefined) return personalPages.value
  const availability = teamAvailability(slug, spend.value?.teams, wiki.settings.value)
  const wikiSettings = teamWikiSettingsPath(slug)
  const atWikiSettings = route.value.fullPath === wikiSettings
  const destinations = [
    { label: t('shell.teamHome'), icon: 'i-lucide-house', section: '' },
    { label: t('shell.agents'), icon: 'i-lucide-bot', section: 'agents' },
    { label: t('shell.skills'), icon: 'i-lucide-book-open', section: 'skills' },
    ...(availability.wiki
      ? [{ label: t('shell.wiki'), icon: 'i-lucide-library', section: 'wiki' }]
      : []),
    { label: t('shell.schedules'), icon: 'i-lucide-alarm-clock', section: 'schedules' },
    ...(availability.spend
      ? [
          {
            label: t('shell.spend'),
            icon: 'i-lucide-wallet',
            section: 'spend',
            warns: spend.value?.warnings.some((warning) => warning.team === slug),
          },
        ]
      : []),
    { label: t('shell.teamMembers'), icon: 'i-lucide-users', section: 'members' },
  ].map(({ section, ...page }) => {
    const to = teamPath(slug, section)
    const legacy = `/${section}`
    return {
      ...page,
      to,
      open:
        route.value.path === to ||
        route.value.path === `${to}/` ||
        (!!section && route.value.path.startsWith(`${to}/`)) ||
        (!!section &&
          !(section === 'wiki' && atWikiSettings) &&
          explicit.value === slug &&
          (route.value.path === legacy || route.value.path.startsWith(`${legacy}/`))),
    }
  })
  if (availability.wikiSettings) {
    destinations.push({
      label: t('shell.wikiSettings'),
      icon: 'i-lucide-settings',
      to: wikiSettings,
      open: atWikiSettings,
    })
  }
  return destinations
})

const current = 'bg-default text-highlighted ring ring-default'
</script>

<template>
  <div class="flex h-full flex-col gap-3 bg-desk px-3 pt-3 pb-2">
    <!-- What does not fit scrolls, and the way out stays in sight. -->
    <div class="-mx-3 flex min-h-0 flex-1 flex-col gap-3 overflow-y-auto px-3">
      <BrandMark :to="home" class="px-1.5" />
      <LanguageChoice class="px-1.5" />
      <UpdateNotice />
      <nav :aria-label="t('shell.main')" class="grid gap-3">
        <UDropdownMenu
          v-if="profiles.length"
          :items="choices"
          :modal="false"
          :content="{ align: 'start' }"
          :ui="{ content: 'w-(--reka-dropdown-menu-trigger-width) max-w-menu' }"
        >
          <UButton
            color="neutral"
            variant="outline"
            :icon="space ? teamMarkIcon(space.mark) : 'i-lucide-user-round'"
            trailing-icon="i-lucide-chevron-down"
            :aria-label="`${t('shell.space')}: ${spaceName}`"
            block
            :ui="{ base: 'min-w-0 justify-start text-start', trailingIcon: 'ml-auto' }"
          >
            <span class="min-w-0 truncate">{{ spaceName }}</span>
          </UButton>
        </UDropdownMenu>
        <div class="flex gap-0.5 rounded-xl bg-accented p-1">
          <NuxtLink
            v-for="tab in tabs"
            :key="tab.to"
            :to="tab.to"
            class="flex h-9 grow items-center justify-center gap-2 rounded-lg px-2 font-medium"
            :class="tab.open ? current : 'hover:text-highlighted'"
            :aria-current="tab.open ? 'page' : undefined"
          >
            <UIcon :name="tab.icon" class="size-4.5" :class="tab.open && 'text-lead'" />
            {{ tab.label }}
          </NuxtLink>
        </div>
        <UButton :to="newChat" block size="lg" icon="i-lucide-plus" class="justify-start">
          {{ t('shell.newChat') }}
        </UButton>
        <div class="grid gap-0.5">
          <NuxtLink
            v-for="page in pages"
            :key="page.to"
            :to="page.to"
            class="flex min-h-9 items-center gap-3 rounded-md px-2.5 font-medium"
            :class="page.open ? current : 'hover:bg-elevated'"
            :aria-current="page.open ? 'page' : undefined"
          >
            <UIcon
              :name="page.icon"
              class="size-4.5 shrink-0"
              :class="page.open ? 'text-lead' : 'text-muted'"
            />
            {{ page.label }}
            <span v-if="page.count" class="ml-auto font-semibold text-error">
              {{ numberText(page.count)
              }}<span class="sr-only"> {{ t('shell.waitingForYou') }}</span>
            </span>
            <template v-if="page.warns">
              <UIcon name="i-lucide-triangle-alert" class="ml-auto size-4 shrink-0 text-error" />
              <span class="sr-only">{{ t('shell.nearLimit') }}</span>
            </template>
          </NuxtLink>
        </div>
      </nav>
      <!-- A new one for another person: an open dialog has the words of the last. -->
      <ConversationList
        :key="`${session.person?.id}/${explicit ?? ''}`"
        :team="explicit"
        class="min-h-40 flex-1 overflow-y-auto rounded-lg bg-default has-data-searching:min-h-96 lg:hidden"
      />
    </div>
    <div class="flex items-center gap-2.5 pl-1.5 text-sm font-medium">
      <FaceMark :name="session.person?.name" size="sm" />
      <span class="min-w-0 truncate">{{ session.person?.name }}</span>
      <UButton
        color="neutral"
        variant="ghost"
        size="sm"
        class="ml-auto shrink-0"
        :loading="leaving"
        @click="signOut"
      >
        {{ t('shell.signOut') }}
      </UButton>
    </div>
  </div>
</template>
