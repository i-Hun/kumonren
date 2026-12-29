<script setup lang="ts">
import { takeReturnAddress } from '~/utils/returnAddress'
import { en, ru } from '@nuxt/ui/locale'
import { language, t } from '~/utils/i18n'

useHead({ htmlAttrs: { lang: language } })

const session = useSessionStore()
const router = useRouter()
const route = useRoute()
const failure = useSignInFailure()

onMounted(session.load)

watch(
  () => session.status,
  (status) => {
    if (status !== 'in') return
    const address = takeReturnAddress(route.path)
    // A previous session can still be live after a failed sign-in.
    if (address && !failure.value) void router.replace(address)
  },
)
</script>

<template>
  <UApp :locale="language() === 'ru' ? ru : en">
    <!-- Out of sight while the person signs in again; the address stays too. -->
    <div v-if="session.pagesOf" v-show="session.status === 'in'" :key="session.pagesOf">
      <NuxtLayout>
        <NuxtPage />
      </NuxtLayout>
    </div>
    <SignIn v-if="session.status === 'out'" />
    <LoneSheet v-else-if="session.status !== 'in'">
      <ErrorNote v-if="failure" :text="failure" />
      <ErrorNote
        v-if="session.status === 'unreachable'"
        :title="t('shell.unreachable')"
        :text="session.problem ?? undefined"
        :actions="[{ label: t('shell.retry'), onClick: () => void session.load() }]"
      />
      <p v-else role="status" class="text-muted">{{ t('shell.loading') }}</p>
    </LoneSheet>
  </UApp>
</template>
