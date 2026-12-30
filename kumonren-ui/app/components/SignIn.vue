<script setup lang="ts">
import { keepReturnAddress } from '~/utils/returnAddress'
import { t } from '~/utils/i18n'

const session = useSessionStore()
const route = useRouter().currentRoute
const failure = useSignInFailure()
const token = ref('')
const asking = ref(false)

function rememberPage() {
  if (!failure.value && route.value.path !== '/accounts') keepReturnAddress(route.value.fullPath)
}

async function signIn() {
  asking.value = true
  await session.signIn(token.value)
  asking.value = false
}
</script>

<template>
  <LoneSheet>
    <BrandMark large />
    <h1 class="text-3xl font-bold text-highlighted">{{ t('shell.signInTitle') }}</h1>
    <ErrorNote v-if="failure" :text="failure" />
    <UButton
      v-if="session.way?.kind === 'company'"
      :to="session.way.path"
      external
      size="xl"
      class="justify-center"
      @click="rememberPage"
    >
      {{ t('shell.company') }}
    </UButton>
    <form v-else class="grid gap-4" @submit.prevent="signIn">
      <UFormField :label="t('shell.token')" name="token" required>
        <UInput
          v-model="token"
          type="password"
          name="token"
          autocomplete="current-password"
          size="xl"
          required
          autofocus
          class="w-full"
        />
      </UFormField>
      <ErrorNote v-if="session.problem" :text="session.problem" />
      <UButton type="submit" size="xl" class="justify-center" :loading="asking">{{
        t('shell.signIn')
      }}</UButton>
    </form>
    <LanguageChoice />
  </LoneSheet>
</template>
