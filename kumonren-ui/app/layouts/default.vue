<script setup lang="ts">
const session = useSessionStore()
const conversations = useConversationsStore()
const route = useRoute()
/** On these pages the list of conversations stands beside the page. */
const talking = computed(() => route.path === '/' || /^\/[ct]\//.test(route.path))

// Here and not in the menu, which is on the page twice.
watch(
  () => session.person?.id,
  (id) => {
    if (id !== undefined) void conversations.load()
  },
  { immediate: true },
)

// The layout stays while the person signs in again. A 401 of a reading then
// would wipe what the sign-in says.
function readWhenSeen() {
  if (session.person && document.visibilityState === 'visible') void conversations.load()
}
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
        <ConversationList :key="session.person?.id" class="h-full overflow-y-auto" />
      </div>
      <slot />
    </div>
  </div>
</template>
