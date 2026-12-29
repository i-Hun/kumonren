<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

const api = useHub()
const provider = ref<{ server: string; address: string }>()
const problem = shallowRef<Failure | 'address'>()

async function advance() {
  problem.value = undefined
  provider.value = undefined
  const step = await outcome(api.POST('/api/v1/login/accounts'))
  if (!step.ok) {
    problem.value = step
    return
  }
  const { server, address } = step.data
  // Only the hub's next provider may take the browser outside Kumonren.
  const valid =
    server === undefined
      ? ['/app/', '/app/background'].includes(address)
      : URL.parse(address)?.protocol === 'https:'
  if (!valid) {
    problem.value = 'address'
    return
  }
  if (server !== undefined) provider.value = { server, address }
  await navigateTo(address, { external: true, replace: true })
}

useWhenSignedIn(advance)
</script>

<template>
  <ScrollPage :title="t('admin.connecting')">
    <ErrorNote
      v-if="problem"
      :text="problem === 'address' ? t('admin.invalidAddress') : problemText(problem)"
    />
    <p v-else-if="provider">
      <a :href="provider.address" class="text-lead underline underline-offset-4">{{
        provider.server
      }}</a>
    </p>
    <p v-else role="status">{{ t('admin.loading') }}</p>
    <UButton v-if="problem || provider" to="/app/accounts" external>
      {{ problem ? t('admin.tryAgain') : t('admin.skip') }}
    </UButton>
  </ScrollPage>
</template>
