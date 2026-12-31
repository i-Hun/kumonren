<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { McpServers } from '~/utils/mcpServers'
import type { Failure, Outcome } from '~/utils/outcome'

const api = useHub()
const session = useSessionStore()
const found = ref<McpServers>()
const problem = shallowRef<Failure>()
const busy = ref(false)

async function load() {
  if (!session.reviews) return
  const read = await outcome(api.GET('/api/v1/mcp-servers'))
  if (read.ok) found.value = read.data
  else problem.value = read
}

/** One change at a time, and whether it was made. The list is read again either way. */
async function change(send: () => Promise<Outcome<unknown>>): Promise<boolean> {
  busy.value = true
  problem.value = undefined
  const done = await send()
  if (!done.ok) problem.value = done
  await load()
  busy.value = false
  return done.ok
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('admin.toolServers')">
    <p v-if="!session.reviews">{{ t('admin.serversAdmin') }}</p>
    <template v-else>
      <section class="space-y-3">
        <p class="max-w-prose">
          {{ t('admin.serversHint') }}
        </p>
        <p v-if="found" class="max-w-prose text-sm text-muted">
          {{ autonomyText(found.autonomy) }}
        </p>
        <p v-if="found && !found.configured" role="status">
          {{ t('admin.serversKubernetes') }}
        </p>
        <ErrorNote v-if="problem" :text="serverProblem(problem)" />
      </section>

      <template v-if="found?.configured">
        <PageSection :title="t('admin.servers')">
          <p v-if="!found.servers.length">{{ t('admin.noServers') }}</p>
          <ul
            v-else
            :aria-label="t('admin.servers')"
            class="divide-y divide-default border-y border-default"
          >
            <McpServerItem
              v-for="server in found.servers"
              :key="server.name"
              :server="server"
              :teams="found.teams"
              :busy="busy"
              :change="change"
              :readonly="!session.operates"
            />
          </ul>
        </PageSection>

        <!-- A new server is read from its address, which only an administrator may ask for. -->
        <McpServerCreate
          v-if="session.administrator"
          :teams="found.teams"
          :taken="found.servers.map((one) => one.name)"
          :busy="busy"
          :change="change"
        />
      </template>
    </template>
  </ScrollPage>
</template>
