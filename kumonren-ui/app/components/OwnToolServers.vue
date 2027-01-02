<script setup lang="ts">
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

type Servers = components['schemas']['OwnToolServers']

const api = useHub()
/** Undefined until the hub has answered, so nothing shows where it cannot be used. */
const shown = ref<Servers>()
const problem = shallowRef<Failure>()
const busy = ref(false)
const form = reactive({ name: '', url: '', header: '', value: '' })

/** What the hub says is wrong is more use than the name of the refusal. */
const wrong = computed(() => {
  const failure = problem.value
  if (!failure) return ''
  if (failure.code === 'invalid_server_name') return t('admin.invalidName')
  if (failure.code === 'invalid_url') return t('admin.ownUnlisted')
  return failure.problem ?? problemText(failure)
})

async function load() {
  const read = await outcome(api.GET('/api/v1/own-tool-servers'))
  if (read.ok) shown.value = read.data
  else problem.value = read
}

async function change(request: () => Promise<{ ok: true } | Failure>) {
  busy.value = true
  problem.value = undefined
  const done = await request()
  if (done.ok) await load()
  else problem.value = done
  busy.value = false
  return done.ok
}

async function add() {
  const { name, url, header, value } = form
  const added = await change(() =>
    outcome(
      api.PUT('/api/v1/own-tool-servers/{name}', {
        params: { path: { name: name.trim() } },
        body: { url: url.trim(), ...(value && { header: header.trim(), value }) },
      }),
    ),
  )
  if (added) Object.assign(form, { name: '', url: '', header: '', value: '' })
}

function switchTo(name: string, on: boolean) {
  return change(() =>
    outcome(
      api.PUT('/api/v1/own-tool-servers/{name}/on', {
        params: { path: { name } },
        body: { on },
      }),
    ),
  )
}

useWhenSignedIn(load)
</script>

<template>
  <section v-if="shown?.configured || problem" class="space-y-3">
    <h2 class="font-semibold text-highlighted">{{ t('admin.ownServers') }}</h2>
    <p class="text-sm text-muted">{{ t('admin.ownServersHint') }}</p>
    <p v-if="shown?.hosts.length" class="text-sm text-muted">
      {{ t('admin.ownHosts', { hosts: shown.hosts.join(', ') }) }}
    </p>
    <ErrorNote v-if="problem" :text="wrong" />
    <ul v-if="shown?.servers.length" class="divide-y divide-default border-y border-default">
      <li
        v-for="one in shown.servers"
        :key="one.name"
        class="flex flex-wrap items-center gap-2 py-2.5 text-sm"
      >
        <div class="grow">
          <span class="font-semibold text-highlighted">{{ one.name }}</span>
          <p class="text-muted">{{ one.url }}<template v-if="!one.on">, {{ t('admin.off') }}</template></p>
        </div>
        <UButton
          v-if="!one.on && shown.allowed"
          :aria-label="t('admin.enable', { name: one.name })"
          color="neutral"
          variant="outline"
          :disabled="busy"
          @click="switchTo(one.name, true)"
        >
          {{ t('admin.switchOn') }}
        </UButton>
        <UButton
          v-else-if="one.on"
          :aria-label="t('admin.disable', { name: one.name })"
          color="neutral"
          variant="outline"
          :disabled="busy"
          @click="switchTo(one.name, false)"
        >
          {{ t('admin.switchOff') }}
        </UButton>
      </li>
    </ul>
    <form v-if="shown?.allowed" class="flex flex-wrap items-end gap-2" @submit.prevent="add">
      <UFormField :label="t('admin.ownServerName')">
        <UInput v-model="form.name" autocomplete="off" required />
      </UFormField>
      <UFormField :label="t('admin.address')">
        <UInput v-model="form.url" type="url" autocomplete="off" required />
      </UFormField>
      <UFormField :label="t('admin.keyHeader')">
        <UInput v-model="form.header" autocomplete="off" />
      </UFormField>
      <UFormField :label="t('admin.key')" :help="t('admin.headerHint')">
        <UInput v-model="form.value" type="password" autocomplete="off" />
      </UFormField>
      <UButton type="submit" :disabled="busy">{{ t('admin.addServer') }}</UButton>
    </form>
  </section>
</template>
