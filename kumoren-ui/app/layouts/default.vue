<script setup lang="ts">
const session = useSessionStore()
const conversations = useConversationsStore()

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
  <div class="h-dvh md:grid md:grid-cols-[17rem_minmax(0,1fr)] md:grid-rows-[minmax(0,1fr)]">
    <aside class="hidden border-r border-default md:block">
      <SideMenu />
    </aside>
    <slot />
  </div>
</template>
