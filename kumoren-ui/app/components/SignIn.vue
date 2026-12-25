<script setup lang="ts">
import { keepReturnAddress } from '~/utils/returnAddress'

const session = useSessionStore()
const route = useRoute()
const failures: Record<string, string> = {
  start_again: 'This sign-in is no longer valid. Please start again.',
  refused: 'Your company did not let you in.',
  disabled: 'An administrator has closed your access.',
  no_answer: 'Sign-in gives no answer now. Please try again soon.',
}
const failure = computed(() => {
  const reason = route.query.signin
  return typeof reason === 'string' && Object.hasOwn(failures, reason)
    ? failures[reason]
    : undefined
})
const token = ref('')
const asking = ref(false)

function rememberPage() {
  if (!failure.value && route.path !== '/accounts') keepReturnAddress(route.fullPath)
}

async function signIn() {
  asking.value = true
  await session.signIn(token.value)
  asking.value = false
}
</script>

<template>
  <main class="mx-auto flex min-h-dvh max-w-sm flex-col justify-center gap-6 px-4 py-12">
    <BrandMark />
    <h1 class="px-2 text-2xl font-semibold text-highlighted">Sign in</h1>
    <UAlert v-if="failure" role="alert" color="error" variant="subtle" :description="failure" />
    <UButton
      v-if="session.way?.kind === 'company'"
      :to="session.way.path"
      external
      size="lg"
      class="mx-2 justify-center"
      @click="rememberPage"
    >
      Sign in with your company account
    </UButton>
    <form v-else class="grid gap-4 px-2" @submit.prevent="signIn">
      <UFormField label="Local access token" name="token" required>
        <UInput
          v-model="token"
          type="password"
          name="token"
          autocomplete="current-password"
          size="lg"
          required
          autofocus
          class="w-full"
        />
      </UFormField>
      <UAlert
        v-if="session.problem"
        role="alert"
        color="error"
        variant="subtle"
        :description="session.problem"
      />
      <UButton type="submit" size="lg" class="justify-center" :loading="asking">Sign in</UButton>
    </form>
  </main>
</template>
