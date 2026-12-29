<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

const api = useHub()
const agents = useAgents()
const chat = computed(() => agents.value?.chat ?? t('admin.chat'))
const code = ref('')
const unlinked = ref(false)
const problem = shallowRef<Failure>()
const busy = ref(false)

async function ask(request: () => Promise<void>) {
  if (busy.value) return
  busy.value = true
  problem.value = undefined
  code.value = ''
  unlinked.value = false
  await request()
  busy.value = false
}

const getCode = () =>
  ask(async () => {
    const done = await outcome(api.POST('/api/v1/mattermost/code'))
    if (done.ok) code.value = done.data.code
    else problem.value = done
  })

const unlink = () =>
  ask(async () => {
    const done = await outcome(api.DELETE('/api/v1/mattermost'))
    if (done.ok) unlinked.value = true
    else problem.value = done
  })
</script>

<template>
  <ScrollPage :title="chat">
    <ChatNotSent />
    <p class="max-w-prose">{{ t('admin.linkHint') }}</p>
    <div class="flex gap-2">
      <UButton :loading="busy" @click="getCode">{{ t('admin.getCode') }}</UButton>
      <UButton color="neutral" variant="outline" :loading="busy" @click="unlink">{{
        t('admin.unlink')
      }}</UButton>
    </div>
    <p v-if="code">
      {{ t('admin.send') }} <code class="font-mono font-semibold">link {{ code }}</code>
      {{ t('admin.sendToBot') }}
    </p>
    <p v-if="unlinked" role="status">{{ t('admin.unlinked', { chat }) }}</p>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <SharedChats />
  </ScrollPage>
</template>
