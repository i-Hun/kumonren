<script setup lang="ts">
import { Translation as I18nT } from 'vue-i18n'
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

type Connection = components['schemas']['Connection']

const webCommand = './deploy/compose/web.sh on'
const searchFlag = 'webSearch.enabled'
const gatewayFlag = 'mcp.enabled'
const api = useHub()
const connections = ref<Connection[]>()
const problem = shallowRef<Failure>()
const busy = ref(false)

/** How the sign-in at the provider ended: the hub puts it into the address. */
const result = ref(useRoute().query.result)
const ended = computed(() => connectionEnded(result.value))

async function load() {
  const read = await outcome(api.GET('/api/v1/connections'))
  if (read.ok) connections.value = read.data.connections
  else problem.value = read
}

function start() {
  busy.value = true
  problem.value = undefined
  result.value = undefined
}

async function connect(server: string) {
  start()
  const begun = await outcome(
    api.POST('/api/v1/connections/{server}', { params: { path: { server } } }),
  )
  if (begun.ok) await navigateTo(begun.data.address, { external: true })
  else {
    problem.value = begun
    busy.value = false
  }
}

async function disconnect(server: string) {
  start()
  const gone = await outcome(
    api.DELETE('/api/v1/connections/{server}', { params: { path: { server } } }),
  )
  if (gone.ok) await load()
  else problem.value = gone
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('admin.accounts')">
    <section class="space-y-3">
      <p>{{ t('admin.accountsHint') }}</p>
      <p v-if="ended?.good" role="status">{{ ended.text }}</p>
      <ErrorNote v-else-if="ended" :text="ended.text" />
      <ErrorNote v-if="problem" :text="problemText(problem)" />
      <p v-if="connections && !connections.length">{{ t('admin.noServices') }}</p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <li
          v-for="one in connections"
          :key="one.server"
          class="flex flex-wrap items-center gap-2 py-2.5 text-sm"
        >
          <div class="grow">
            <span class="font-semibold text-highlighted">{{ one.server }}</span>
            <p class="text-sm text-muted">{{ one.description || t('admin.noAccess') }}</p>
            <p v-if="one.at_sign_in && !one.connected" class="text-sm text-muted">
              {{ t('admin.nextLogin') }}
            </p>
          </div>
          <UButton
            v-if="one.description"
            :aria-label="
              one.connected
                ? t('admin.connectAgainName', { name: one.server })
                : t('admin.connectName', { name: one.server })
            "
            :color="one.connected ? 'neutral' : 'primary'"
            :variant="one.connected ? 'outline' : 'solid'"
            :disabled="busy"
            @click="connect(one.server)"
          >
            {{ one.connected ? t('admin.connectAgain') : t('admin.connect') }}
          </UButton>
          <UButton
            v-if="one.connected || one.at_sign_in"
            :aria-label="
              one.connected
                ? t('admin.disconnectName', { name: one.server })
                : t('admin.leaveOutName', { name: one.server })
            "
            color="neutral"
            variant="outline"
            :disabled="busy"
            @click="disconnect(one.server)"
          >
            {{ one.connected ? t('admin.disconnect') : t('admin.leaveOut') }}
          </UButton>
        </li>
      </ul>
      <I18nT scope="global" tag="p" class="text-sm text-muted" keypath="admin.webSetup">
        <template #command>
          <code class="font-mono">{{ webCommand }}</code>
        </template>
        <template #search>
          <code class="font-mono">{{ searchFlag }}</code>
        </template>
        <template #gateway>
          <code class="font-mono">{{ gatewayFlag }}</code>
        </template>
        <template #guide>
          <a
            href="https://github.com/i-Hun/kumonren/blob/main/docs/guide/web-search.md"
            class="underline underline-offset-4"
            >{{ t('admin.webSteps') }}</a
          >
        </template>
      </I18nT>
    </section>
    <OwnToolServers class="mt-8" />
    <WebsiteSignIns class="mt-8" />
  </ScrollPage>
</template>
