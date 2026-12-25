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

const link = 'flex min-h-10 items-center gap-2.5 rounded-lg px-2.5 py-1.5 hover:bg-accented'
</script>

<template>
  <div class="flex h-full flex-col gap-4 bg-muted px-3 py-3.5">
    <BrandMark />
    <nav aria-label="Main" class="grid gap-0.5">
      <NuxtLink to="/" :class="link" exact-active-class="bg-tint font-semibold text-primary">
        <UIcon name="i-lucide-plus" class="size-4.5" />
        New conversation
      </NuxtLink>
      <NuxtLink to="/skills" :class="link" exact-active-class="bg-tint font-semibold text-primary">
        <UIcon name="i-lucide-book-open" class="size-4.5" />
        Skills
      </NuxtLink>
      <NuxtLink
        to="/proposals"
        :class="link"
        exact-active-class="bg-tint font-semibold text-primary"
      >
        <UIcon name="i-lucide-git-pull-request" class="size-4.5" />
        Proposed changes
      </NuxtLink>
      <NuxtLink
        v-if="session.administrator"
        to="/people"
        :class="link"
        exact-active-class="bg-tint font-semibold text-primary"
      >
        <UIcon name="i-lucide-user-check" class="size-4.5" />
        People
      </NuxtLink>
      <NuxtLink to="/teams" :class="link" active-class="bg-tint font-semibold text-primary">
        <UIcon name="i-lucide-users" class="size-4.5" />
        Teams
      </NuxtLink>
      <NuxtLink to="/keys" :class="link" exact-active-class="bg-tint font-semibold text-primary">
        <UIcon name="i-lucide-key-round" class="size-4.5" />
        Keys for programs
      </NuxtLink>
      <NuxtLink
        to="/connections"
        :class="link"
        exact-active-class="bg-tint font-semibold text-primary"
      >
        <UIcon name="i-lucide-plug" class="size-4.5" />
        Your accounts
      </NuxtLink>
      <NuxtLink
        v-if="agents?.mattermost"
        to="/mattermost"
        :class="link"
        active-class="bg-tint font-semibold text-primary"
      >
        <UIcon name="i-lucide-link" class="size-4.5" />
        Mattermost
      </NuxtLink>
      <NuxtLink
        v-if="agents?.company_sign_in"
        to="/background"
        :class="link"
        active-class="bg-tint font-semibold text-primary"
      >
        <UIcon name="i-lucide-moon" class="size-4.5" />
        Work while you are away
      </NuxtLink>
    </nav>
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
