<script setup lang="ts">
import { keepReturnAddress } from '~/utils/returnAddress'
import { t } from '~/utils/i18n'

const session = useSessionStore()
const route = useRouter().currentRoute
const failure = useSignInFailure()
const token = ref('')
const asking = ref(false)
/** The address of the emergency account: the guide names it, no page leads there. */
const emergency = computed(() => route.value.query.signin === 'emergency')
const company = computed(() => (session.way?.kind === 'company' ? session.way.path : undefined))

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
      v-if="company"
      :to="company"
      external
      size="xl"
      class="justify-center"
      @click="rememberPage"
    >
      {{ t('shell.company') }}
    </UButton>
    <form v-if="!company || emergency" class="grid gap-4" @submit.prevent="signIn">
      <p v-if="company">{{ t('shell.emergencyHint') }}</p>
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
