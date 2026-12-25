<script setup lang="ts">
import { keepReturnAddress } from '~/utils/returnAddress'

const session = useSessionStore()
const route = useRoute()
const failure = useSignInFailure()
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
    <BrandMark large />
    <h1 class="text-lg font-semibold text-highlighted">Sign in</h1>
    <ErrorNote v-if="failure" :text="failure" />
    <UButton
      v-if="session.way?.kind === 'company'"
      :to="session.way.path"
      external
      size="lg"
      class="justify-center"
      @click="rememberPage"
    >
      Sign in with your company account
    </UButton>
    <form v-else class="grid gap-4" @submit.prevent="signIn">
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
      <ErrorNote v-if="session.problem" :text="session.problem" />
      <UButton type="submit" size="lg" class="justify-center" :loading="asking">Sign in</UButton>
    </form>
  </main>
</template>
