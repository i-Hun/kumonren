<script setup lang="ts">
const api = useHub()
const agents = useAgents()
const chat = computed(() => agents.value?.chat ?? 'Chat')
const code = ref('')
const unlinked = ref(false)
const problem = ref('')
const busy = ref(false)

async function ask(request: () => Promise<void>) {
  if (busy.value) return
  busy.value = true
  problem.value = ''
  code.value = ''
  unlinked.value = false
  await request()
  busy.value = false
}

const getCode = () =>
  ask(async () => {
    const done = await outcome(api.POST('/api/v1/mattermost/code'))
    if (done.ok) code.value = done.data.code
    else problem.value = problemText(done)
  })

const unlink = () =>
  ask(async () => {
    const done = await outcome(api.DELETE('/api/v1/mattermost'))
    if (done.ok) unlinked.value = true
    else problem.value = problemText(done)
  })
</script>

<template>
  <ScrollPage :title="chat">
    <ChatNotSent />
    <p class="max-w-prose">Get a code and send it to the bot of Kumonren in a private message.</p>
    <div class="flex gap-2">
      <UButton :loading="busy" @click="getCode">Get a code</UButton>
      <UButton color="neutral" variant="outline" :loading="busy" @click="unlink">Unlink</UButton>
    </div>
    <p v-if="code">
      Send <code class="font-mono font-semibold">link {{ code }}</code> to the bot within 10
      minutes.
    </p>
    <p v-if="unlinked" role="status">Your {{ chat }} account is not linked.</p>
    <ErrorNote v-if="problem" :text="problem" />
  </ScrollPage>
</template>
