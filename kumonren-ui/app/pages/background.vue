<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

type Grant = 'absent' | 'given' | 'withdrawn'

const api = useHub()
const grant = ref<Grant | null>(null)
const problem = shallowRef<Failure>()
const busy = ref(false)

const states = computed<Record<Grant, string>>(() => ({
  absent: t('admin.absent'),
  given: t('admin.given'),
  withdrawn: t('admin.withdrawal'),
}))

async function load() {
  const read = await outcome(api.GET('/api/v1/background'))
  if (read.ok) grant.value = read.data.grant
  else problem.value = read
}

async function set(allowed: boolean) {
  busy.value = true
  problem.value = undefined
  const done = await outcome(api.PUT('/api/v1/background', { body: { allowed } }))
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
}

useWhenSignedIn(() => {
  problem.value = undefined
  return load()
})
</script>

<template>
  <ScrollPage :title="t('admin.background')">
    <p v-if="grant" class="max-w-prose">{{ states[grant] }}</p>
    <p v-if="grant === 'absent' || grant === 'given'" class="max-w-prose text-sm text-muted">
      {{ t('admin.backgroundHint') }}
    </p>
    <div class="flex gap-2">
      <UButton v-if="grant === 'given'" :loading="busy" @click="set(false)">{{
        t('admin.withdraw')
      }}</UButton>
      <UButton v-else-if="grant === 'withdrawn'" :loading="busy" @click="set(true)">
        {{ t('admin.allowAgain') }}
      </UButton>
      <!-- A page of the hub: it goes to the company sign-in and comes back here. -->
      <template v-if="grant === 'absent'">
        <UButton to="/login/background?to=app" external>{{ t('admin.allow') }}</UButton>
        <UButton color="neutral" variant="outline" :loading="busy" @click="set(false)">
          {{ t('admin.noAsk') }}
        </UButton>
      </template>
    </div>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
  </ScrollPage>
</template>
