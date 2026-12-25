<script setup lang="ts">
const session = useSessionStore()
const toast = useToast()
const leaving = ref(false)
const agents = useAgents()

async function signOut() {
  leaving.value = true
  const ended = await session.signOut()
  leaving.value = false
  if (!ended.ok && ended.status !== 401) {
    toast.add({ title: 'You are still signed in', description: problemText(ended), color: 'error' })
  }
}

const pages = computed(() => [
  { label: 'New conversation', icon: 'i-lucide-plus', to: '/', exact: true },
  { label: 'Skills', icon: 'i-lucide-book-open', to: '/skills', exact: true },
  { label: 'Proposed changes', icon: 'i-lucide-git-pull-request', to: '/proposals', exact: true },
  ...(session.administrator
    ? [{ label: 'People', icon: 'i-lucide-user-check', to: '/people', exact: true }]
    : []),
  { label: 'Teams', icon: 'i-lucide-users', to: '/teams' },
  { label: 'Keys for programs', icon: 'i-lucide-key-round', to: '/keys', exact: true },
  { label: 'Your accounts', icon: 'i-lucide-plug', to: '/connections', exact: true },
  ...(agents.value?.mattermost
    ? [{ label: 'Mattermost', icon: 'i-lucide-link', to: '/mattermost' }]
    : []),
  ...(agents.value?.company_sign_in
    ? [{ label: 'Work while you are away', icon: 'i-lucide-moon', to: '/background' }]
    : []),
])
</script>

<template>
  <div class="flex h-full flex-col gap-6 bg-muted px-3 py-4">
    <BrandMark class="px-2" />
    <UNavigationMenu aria-label="Main" orientation="vertical" :items="pages" />
    <!-- A new one for another person: an open dialog has the words of the last. -->
    <ConversationList :key="session.person?.id" class="min-h-0 flex-1 overflow-y-auto" />
    <div class="flex items-center justify-between gap-2 border-t border-default px-2.5 pt-2">
      <span class="min-w-0 truncate">{{ session.person?.name }}</span>
      <UButton color="neutral" variant="ghost" size="sm" :loading="leaving" @click="signOut">
        Sign out
      </UButton>
    </div>
  </div>
</template>
