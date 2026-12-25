<script setup lang="ts">
const api = useHub()
const provider = ref<{ server: string; address: string }>()
const problem = ref('')

async function advance() {
  problem.value = ''
  provider.value = undefined
  const step = await outcome(api.POST('/api/v1/login/accounts'))
  if (!step.ok) {
    problem.value = problemText(step)
    return
  }
  const { server, address } = step.data
  // Only the hub's next provider may take the browser outside Kumonren.
  const valid =
    server === undefined
      ? ['/app/', '/app/background'].includes(address)
      : URL.parse(address)?.protocol === 'https:'
  if (!valid) {
    problem.value = 'The hub gave an invalid address for this step.'
    return
  }
  if (server !== undefined) provider.value = { server, address }
  await navigateTo(address, { external: true, replace: true })
}

useWhenSignedIn(advance)
</script>

<template>
  <ScrollPage title="Connecting your accounts">
    <ErrorNote v-if="problem" :text="problem" />
    <p v-else-if="provider">
      <a :href="provider.address" class="text-lead underline underline-offset-4">{{
        provider.server
      }}</a>
    </p>
    <p v-else role="status">Loading…</p>
    <UButton v-if="problem || provider" to="/app/accounts" external>
      {{ problem ? 'Try again' : 'Go on without it' }}
    </UButton>
  </ScrollPage>
</template>
