<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { paths } from '~/types/api'

type ChatWord =
  paths['/api/v1/mattermost']['get']['responses'][200]['content']['application/json']['chats'][number]['chat']

const api = useHub()
const agents = useAgents()
const chat = computed(() => agents.value?.chat ?? t('admin.chat'))
const code = ref('')
/** With several chats each account is unlinked by itself. */
const chats = ref<{ chat: ChatWord; name: string }[]>([])
const unlinked = ref('')
const problem = shallowRef<Failure>()
const busy = ref(false)

async function ask(request: () => Promise<void>) {
  if (busy.value) return
  busy.value = true
  problem.value = undefined
  code.value = ''
  unlinked.value = ''
  await request()
  busy.value = false
}

const getCode = () =>
  ask(async () => {
    const done = await outcome(api.POST('/api/v1/mattermost/code'))
    if (done.ok) code.value = done.data.code
    else problem.value = done
  })

const unlink = (word?: ChatWord, name = chat.value) =>
  ask(async () => {
    const done = await outcome(
      api.DELETE('/api/v1/mattermost', word && { params: { query: { chat: word } } }),
    )
    if (done.ok) unlinked.value = name
    else problem.value = done
  })

useWhenSignedIn(async () => {
  const read = await outcome(api.GET('/api/v1/mattermost'))
  if (read.ok) chats.value = read.data.chats
})
</script>

<template>
  <ScrollPage :title="chat">
    <ChatNotSent />
    <p class="max-w-prose">{{ t('admin.linkHint') }}</p>
    <div class="flex flex-wrap gap-2">
      <UButton :loading="busy" @click="getCode">{{ t('admin.getCode') }}</UButton>
      <template v-if="chats.length > 1">
        <UButton
          v-for="one in chats"
          :key="one.chat"
          color="neutral"
          variant="outline"
          :loading="busy"
          @click="unlink(one.chat, one.name)"
          >{{ t('admin.unlinkName', { chat: one.name }) }}</UButton
        >
      </template>
      <UButton v-else color="neutral" variant="outline" :loading="busy" @click="unlink()">{{
        t('admin.unlink')
      }}</UButton>
    </div>
    <p v-if="code">
      {{ t('admin.send') }} <code class="font-mono font-semibold">link {{ code }}</code>
      {{ t('admin.sendToBot') }}
    </p>
    <p v-if="unlinked" role="status">{{ t('admin.unlinked', { chat: unlinked }) }}</p>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <SharedChats />
    <ThreadDestinations />
  </ScrollPage>
</template>
