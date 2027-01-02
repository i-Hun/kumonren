<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { paths } from '~/types/api'
import { outcome, problemText, type Failure } from '~/utils/outcome'

type Status = paths['/api/v1/setup/status']['get']['responses'][200]['content']['application/json']

const api = useHub()
const session = useSessionStore()
const status = shallowRef<Status>()
const problem = shallowRef<Failure>()
let request: AbortController | undefined

async function load() {
  request?.abort()
  request = new AbortController()
  const { signal } = request
  problem.value = undefined
  const answer = await outcome(api.GET('/api/v1/setup/status', { signal }))
  if (signal.aborted) return
  if (answer.ok) status.value = answer.data
  else problem.value = answer
}

onMounted(load)
watch(() => session.formKey, load)
onScopeDispose(() => request?.abort())
</script>

<template>
  <section class="space-y-3">
    <p class="max-w-prose">{{ t('setup.teamIntro') }}</p>
    <ErrorNote
      v-if="problem"
      :text="problemText(problem)"
      :actions="[{ label: t('chat.readAgain'), onClick: load }]"
    />
    <ul v-else-if="status" class="list-disc space-y-2 ps-5 text-sm">
      <li v-if="status.skipped.includes('chat')">{{ t('setup.chatSkipped') }}</li>
      <li v-if="status.skipped.includes('public_address')">
        {{ t('setup.publicAddressNotChecked') }}
      </li>
      <li v-if="status.not_checked.includes('sign_in')">{{ t('setup.signInNotChecked') }}</li>
      <li v-if="status.unknown_settings.length">
        {{ t('setup.unknownSettings', { names: status.unknown_settings.join(', ') }) }}
      </li>
    </ul>
    <p v-else role="status" class="text-muted">{{ t('shell.loading') }}</p>
  </section>
</template>
