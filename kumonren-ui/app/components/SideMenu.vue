<script setup lang="ts">
import { t, numberText } from '~/utils/i18n'
const session = useSessionStore()
const toast = useToast()
const route = useRoute()
const leaving = ref(false)
const agents = useAgents()
const { setup } = useSetup()
const { spend, load: loadSpend } = useSpend()
useWhenSignedIn(loadSpend)
const wiki = useWiki()
useWhenSignedIn(wiki.load)
// A limit may be near after the work that the person just watched.
watch(() => route.path, loadSpend)
// Only where there are others can a call wait for the yes of this person.
const { waiting, load: loadApprovals } = useApprovals()
const others = computed(() => !!agents.value?.company_sign_in)
watch(
  [others, () => route.path, () => session.person?.id],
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

const onBoard = computed(() => /^\/teams\/[^/]+\/board(\/|$)/.test(route.path))
const tabs = computed(() => {
  const team = agents.value?.teams[0]
  return [
    {
      label: t('shell.conversations'),
      icon: 'i-lucide-messages-square',
      to: '/',
      open: route.path === '/' || /^\/[ct]\//.test(route.path),
    },
    {
      label: t('shell.board'),
      icon: 'i-lucide-list-checks',
      to: team === undefined ? '/board' : `/teams/${encodeURIComponent(team)}/board`,
      open: onBoard.value || (team === undefined && /^\/board(\/|$)/.test(route.path)),
    },
  ]
})

const pages = computed(() =>
  [
    { label: t('shell.agents'), icon: 'i-lucide-bot', to: '/agents' },
    { label: t('shell.skills'), icon: 'i-lucide-book-open', to: '/skills', exact: true },
    {
      label: t('shell.proposals'),
      icon: 'i-lucide-git-pull-request',
      to: '/proposals',
      exact: true,
    },
    ...(session.administrator
      ? [
          { label: t('shell.people'), icon: 'i-lucide-user-check', to: '/people', exact: true },
          // A lead of a team comes to it from the page of the team.
          { label: t('shell.audit'), icon: 'i-lucide-scroll-text', to: '/audit', exact: true },
          { label: t('shell.servers'), icon: 'i-lucide-server', to: '/mcp-servers', exact: true },
          { label: t('providers.title'), icon: 'i-lucide-cloud', to: '/providers', exact: true },
        ]
      : []),
    ...(others.value || session.administrator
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
    ...(agents.value?.teams.length
      ? [{ label: t('personalBoard.title'), icon: 'i-lucide-list-checks', to: '/board' }]
      : []),
    { label: t('shell.teams'), icon: 'i-lucide-users', to: '/teams' },
    { label: t('shell.schedules'), icon: 'i-lucide-alarm-clock', to: '/schedules', exact: true },
    { label: t('shell.memory'), icon: 'i-lucide-brain', to: '/memory', exact: true },
    ...(wiki.shows.value
      ? [{ label: t('shell.wiki'), icon: 'i-lucide-library', to: '/wiki' }]
      : []),
    { label: t('shell.keys'), icon: 'i-lucide-key-round', to: '/keys', exact: true },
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
      route.path === page.to ||
      (!page.exact && !onBoard.value && route.path.startsWith(`${page.to}/`)),
  })),
)

const current = 'bg-default text-highlighted ring ring-default'
</script>

<template>
  <div class="flex h-full flex-col gap-3 bg-desk px-3 pt-3 pb-2">
    <!-- What does not fit scrolls, and the way out stays in sight. -->
    <div class="-mx-3 flex min-h-0 flex-1 flex-col gap-3 overflow-y-auto px-3">
      <BrandMark class="px-1.5" />
      <LanguageChoice class="px-1.5" />
      <UpdateNotice />
      <nav :aria-label="t('shell.main')" class="grid gap-3">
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
        <UButton to="/" block size="lg" icon="i-lucide-plus" class="justify-start">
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
            <span v-if="'count' in page && page.count" class="ml-auto font-semibold text-error">
              {{ numberText(page.count)
              }}<span class="sr-only"> {{ t('shell.waitingForYou') }}</span>
            </span>
            <template v-if="'warns' in page && page.warns">
              <UIcon name="i-lucide-triangle-alert" class="ml-auto size-4 shrink-0 text-error" />
              <span class="sr-only">{{ t('shell.nearLimit') }}</span>
            </template>
          </NuxtLink>
        </div>
      </nav>
      <!-- A new one for another person: an open dialog has the words of the last. -->
      <ConversationList
        :key="session.person?.id"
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
