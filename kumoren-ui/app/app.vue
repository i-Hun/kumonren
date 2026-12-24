<script setup lang="ts">
import { takeReturnAddress } from '~/utils/returnAddress'

const session = useSessionStore()
const router = useRouter()
const route = useRoute()

onMounted(session.load)

// Back from the sign-in of a company, which always ends on the first page.
watch(
  () => session.status,
  (status) => {
    if (status !== 'in') return
    const address = takeReturnAddress()
    if (address && route.path === '/') void router.replace(address)
  },
)
</script>

<template>
  <UApp>
    <!-- In place of the page: the address stays while the person signs in. -->
    <NuxtLayout v-if="session.status === 'in'">
      <NuxtPage />
    </NuxtLayout>
    <SignIn v-else-if="session.status === 'out'" />
    <main v-else class="mx-auto max-w-sm px-4 py-24">
      <UAlert
        v-if="session.status === 'unreachable'"
        color="error"
        variant="subtle"
        icon="i-lucide-unplug"
        title="The hub cannot be reached"
        :description="session.problem ?? undefined"
        :actions="[{ label: 'Try again', onClick: () => void session.load() }]"
      />
      <p v-else role="status" class="text-center text-muted">Loading…</p>
    </main>
  </UApp>
</template>
