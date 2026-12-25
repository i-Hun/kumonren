<script setup lang="ts">
type Grant = 'absent' | 'given' | 'withdrawn'

const api = useHub()
const grant = ref<Grant | null>(null)
const problem = ref('')
const busy = ref(false)

const states: Record<Grant, string> = {
  absent: 'Kumonren has no permission to work for you while you are away.',
  given: 'Kumonren may finish your work while you are away.',
  withdrawn: 'You have withdrawn the permission. Kumonren works for you only while you are here.',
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
    <p v-if="grant" class="max-w-prose">{{ states[grant] }}</p>
    <p v-if="grant === 'absent' || grant === 'given'" class="max-w-prose text-sm text-muted">
      For this Kumonren keeps a token of your company sign-in, encrypted. It uses the token only to
      ask whether your account is still open.
    </p>
    <div class="flex gap-2">
      <UButton v-if="grant === 'given'" :loading="busy" @click="set(false)">Withdraw</UButton>
      <UButton v-else-if="grant === 'withdrawn'" :loading="busy" @click="set(true)">
        Allow again
      </UButton>
      <!-- A page of the hub: it goes to the company sign-in and comes back here. -->
      <template v-if="grant === 'absent'">
        <UButton to="/login/background?to=app" external>Allow</UButton>
        <UButton color="neutral" variant="outline" :loading="busy" @click="set(false)">
          Do not ask at sign-in
        </UButton>
      </template>
    </div>
    <ErrorNote v-if="problem" :text="problem" />
  </ScrollPage>
</template>
