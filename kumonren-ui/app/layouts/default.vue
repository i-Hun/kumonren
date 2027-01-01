<script setup lang="ts">
import { explicitTeam } from '~/utils/teamSpace'

const session = useSessionStore()
const conversations = useConversationsStore()
const chat = useChatStore()
const route = useRouter().currentRoute
const team = computed(() => explicitTeam(route.value))
const { profiles } = useTeamProfiles()
const canRead = computed(
  () =>
    session.status === 'in' &&
    !!session.person &&
    (team.value === undefined || profiles.value.some(({ slug }) => slug === team.value)),
)
/** On these pages the list of conversations stands beside the page. */
const talking = computed(
  () =>
    route.value.path === '/' ||
    /^\/[ct]\//.test(route.value.path) ||
    /^\/teams\/[^/]+\/conversations\/(?:new\/?$|c\/)/.test(route.value.path),
)

// Here and not in the menu, which is on the page twice.
watch(
  [() => session.person?.id, team, canRead],
  ([id, slug, readable]) => {
    if (id === undefined && slug === undefined) return
    conversations.selectScope(slug ?? null, readable)
    if (readable) void conversations.load()
  },
  { immediate: true },
)

// The layout stays while the person signs in again. A 401 of a reading then
// would wipe what the sign-in says.
// A tab may be opened in the background.
const visible = ref(document.visibilityState === 'visible')
function readWhenSeen() {
  visible.value = document.visibilityState === 'visible'
  if (!canRead.value || !visible.value) return
  void conversations.load()
  void chat.refresh()
}
// The list follows the work: often while something runs.
const runs = computed(() =>
  [...conversations.active, ...(conversations.entries ?? [])].some(
    ({ state }) => state === 'waiting' || state === 'working',
  ),
)
useRefreshWhile(
  () => canRead.value && visible.value,
  () => conversations.refresh(),
  () => (runs.value ? 3000 : 15_000),
)
onMounted(() => document.addEventListener('visibilitychange', readWhenSeen))
onBeforeUnmount(() => document.removeEventListener('visibilitychange', readWhenSeen))
</script>

<template>
  <div
    class="grid h-dvh grid-cols-1 grid-rows-[minmax(0,1fr)] bg-desk md:grid-cols-[var(--container-menu)_minmax(0,1fr)] md:py-2 md:pr-2"
  >
    <aside class="hidden min-h-0 md:block">
      <SideMenu />
    </aside>
    <div
      class="grid min-h-0 min-w-0 grid-cols-1 grid-rows-[minmax(0,1fr)] overflow-hidden bg-default md:rounded-xl md:border md:border-default"
      :class="talking && 'lg:grid-cols-[var(--container-list)_minmax(0,1fr)]'"
    >
      <div v-if="talking" class="min-h-0 border-r border-default max-lg:hidden">
        <ConversationList
          :key="`${session.person?.id}/${team ?? ''}`"
          :team="team"
          class="h-full overflow-y-auto"
        />
      </div>
      <slot />
    </div>
  </div>
</template>
