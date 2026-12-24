<script setup lang="ts">
type Grant = 'absent' | 'given' | 'withdrawn'

const api = useHub()
const grant = ref<Grant | null>(null)
const problem = ref('')
const busy = ref(false)

const states: Record<Grant, string> = {
  absent: 'Kumoren has no permission to work for you while you are away.',
  given: 'Kumoren may finish your work while you are away.',
  withdrawn: 'You have withdrawn the permission. Kumoren works for you only while you are here.',
}

async function load() {
  const read = await outcome(api.GET('/api/v1/background'))
  if (read.ok) grant.value = read.data.grant
  else problem.value = problemText(read)
}

async function set(allowed: boolean) {
  busy.value = true
  problem.value = ''
  const done = await outcome(api.PUT('/api/v1/background', { body: { allowed } }))
  if (!done.ok) problem.value = problemText(done)
  await load()
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = ''
  return load()
})
</script>

<template>
  <ScrollPage title="Work while you are away">
    <p v-if="grant">{{ states[grant] }}</p>
    <div class="flex gap-2">
      <UButton v-if="grant === 'given'" :loading="busy" @click="set(false)">Withdraw</UButton>
      <UButton v-else-if="grant === 'withdrawn'" :loading="busy" @click="set(true)">
        Allow again
      </UButton>
      <!-- A page of the hub: it goes to the company sign-in and comes back here. -->
      <UButton v-if="grant === 'absent'" to="/login/background?to=app" external>Allow</UButton>
    </div>
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
  </ScrollPage>
</template>
