<script setup lang="ts">
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

type Stored = components['schemas']['SignIn']

const api = useHub()
/** Undefined until the hub has answered, so nothing shows where it cannot be used. */
const stored = ref<Stored[]>()
const problem = shallowRef<Failure>()
const busy = ref(false)
const form = reactive({ address: '', username: '', password: '' })

async function load() {
  const read = await outcome(api.GET('/api/v1/sign-ins'))
  if (read.ok) stored.value = read.data.sign_ins
  else if (read.code !== 'browser_not_set_up') problem.value = read
}

async function add() {
  busy.value = true
  problem.value = undefined
  const saved = await outcome(api.POST('/api/v1/sign-ins', { body: { ...form } }))
  if (saved.ok) {
    Object.assign(form, { address: '', username: '', password: '' })
    await load()
  } else problem.value = saved
  busy.value = false
}

async function remove(address: string) {
  busy.value = true
  problem.value = undefined
  const gone = await outcome(api.DELETE('/api/v1/sign-ins', { body: { address } }))
  if (gone.ok) await load()
  else problem.value = gone
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <section v-if="stored || problem" class="space-y-3">
    <h2 class="font-semibold text-highlighted">{{ t('admin.signIns') }}</h2>
    <p class="text-sm text-muted">{{ t('admin.signInsHint') }}</p>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <ul v-if="stored?.length" class="divide-y divide-default border-y border-default">
      <li
        v-for="one in stored"
        :key="one.address"
        class="flex flex-wrap items-center gap-2 py-2.5 text-sm"
      >
        <div class="grow">
          <span class="font-semibold text-highlighted">{{ one.address }}</span>
          <p class="text-muted">{{ one.username }}</p>
        </div>
        <UButton
          :aria-label="t('admin.signInDeleteName', { name: one.address })"
          color="neutral"
          variant="outline"
          :disabled="busy"
          @click="remove(one.address)"
        >
          {{ t('admin.signInDelete') }}
        </UButton>
      </li>
    </ul>
    <form v-if="stored" class="flex flex-wrap items-end gap-2" @submit.prevent="add">
      <UFormField :label="t('admin.signInAddress')">
        <UInput v-model="form.address" type="url" autocomplete="off" required />
      </UFormField>
      <UFormField :label="t('admin.signInUsername')">
        <UInput v-model="form.username" autocomplete="off" required />
      </UFormField>
      <UFormField :label="t('admin.signInPassword')">
        <UInput v-model="form.password" type="password" autocomplete="off" required />
      </UFormField>
      <UButton type="submit" :disabled="busy">{{ t('admin.signInAdd') }}</UButton>
    </form>
  </section>
</template>
