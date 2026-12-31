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
/** A program in a terminal sent the person here to choose a provider. */
const terminal = computed(() => route.value.query.signin === 'terminal')
const company = computed(() => {
  const way = session.way
  if (way?.kind !== 'company') return undefined
  // Without a name the hub would send the browser here again.
  return terminal.value ? `${way.terminal_path}?provider=` : way.path
})
const others = computed(() => (session.way?.kind === 'company' ? (session.way.others ?? []) : []))

function rememberPage() {
  if (!failure.value && !terminal.value && route.value.path !== '/accounts')
    keepReturnAddress(route.value.fullPath)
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
    <p v-if="terminal">{{ t('shell.terminalChoice') }}</p>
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
    <UButton
      v-for="other in others"
      :key="other.path"
      :to="terminal ? other.terminal_path : other.path"
      external
      size="xl"
      color="neutral"
      variant="outline"
      class="justify-center wrap-anywhere"
      @click="rememberPage"
    >
      {{ other.label }}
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
