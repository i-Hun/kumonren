<script setup lang="ts">
import type { McpServers } from '~/utils/mcpServers'
import type { Outcome } from '~/utils/outcome'

const onlyAdministrators = 'Only an administrator manages tool servers.'

const api = useHub()
const session = useSessionStore()
const found = ref<McpServers>()
const problem = ref('')
const busy = ref(false)

async function load() {
  if (!session.administrator) return
  const read = await outcome(api.GET('/api/v1/mcp-servers'))
  if (read.ok) found.value = read.data
  else problem.value = serverProblem(read)
}

/** One change at a time, and whether it was made. The list is read again either way. */
async function change(send: () => Promise<Outcome<unknown>>): Promise<boolean> {
  busy.value = true
  problem.value = ''
  const done = await send()
  if (!done.ok) problem.value = serverProblem(done)
  await load()
  busy.value = false
  return done.ok
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Tool servers">
    <p v-if="!session.administrator">{{ onlyAdministrators }}</p>
    <template v-else>
      <section class="space-y-3">
        <p class="max-w-prose">
          Agents get tools from these MCP servers. A tool that you do not offer does not exist for
          anybody.
        </p>
        <p v-if="found" class="max-w-prose text-sm text-muted">
          {{ autonomyText(found.autonomy) }}
        </p>
        <p v-if="found && !found.configured" role="status">
          This installation runs no tool servers. In Kubernetes set mcp.enabled.
        </p>
        <ErrorNote v-if="problem" :text="problem" />
      </section>

      <template v-if="found?.configured">
        <PageSection title="Servers">
          <p v-if="!found.servers.length">There is no server yet.</p>
          <ul v-else aria-label="Servers" class="divide-y divide-default border-y border-default">
            <McpServerItem
              v-for="server in found.servers"
              :key="server.name"
              :server="server"
              :teams="found.teams"
              :busy="busy"
              :change="change"
            />
          </ul>
        </PageSection>

        <McpServerCreate
          :teams="found.teams"
          :taken="found.servers.map((one) => one.name)"
          :busy="busy"
          :change="change"
        />
      </template>
    </template>
  </ScrollPage>
</template>
