<script setup lang="ts">
import type { SkillImport } from '~/utils/skillImport'

/** What one import brought. The drafts may have moved on since. */
defineProps<{ imported: SkillImport }>()

const session = useSessionStore()
</script>

<template>
  <div class="space-y-3 text-sm">
    <p class="wrap-anywhere text-muted">
      {{ imported.source.kind === 'git' ? 'Commit' : 'SHA-256 of the archive' }}
      <span class="font-mono text-xs">{{
        imported.source.kind === 'git' ? imported.source.commit : imported.source.package_sha256
      }}</span>
    </p>
    <p v-if="!imported.skills.length">No draft was made.</p>
    <template v-else>
      <p>These drafts are not in use. Read each one, then send it to review.</p>
      <ul aria-label="Drafts" class="divide-y divide-default border-y border-default">
        <li v-for="skill in imported.skills" :key="skill.name" class="py-2 wrap-anywhere">
          <ULink
            :to="skillPage(imported.scope, skill.name, `/versions/${skill.version}`)"
            class="font-semibold"
            >{{ skill.name }}</ULink
          >
          <span class="ml-2 text-muted">version {{ skill.version }}</span>
        </li>
      </ul>
    </template>
    <template v-if="imported.left_out.length">
      <p>Left out:</p>
      <SkillLeftOut :entries="imported.left_out" />
    </template>
    <template v-if="imported.mcp_servers.length">
      <p>
        The package names these MCP servers. None was connected: an administrator adds them on the
        page
        <ULink v-if="session.administrator" to="/mcp-servers">Tool servers</ULink>
        <template v-else>Tool servers</template>.
      </p>
      <ul aria-label="MCP servers" class="space-y-1">
        <li
          v-for="server in imported.mcp_servers"
          :key="`${server.name} ${server.url} ${server.transport}`"
          class="wrap-anywhere"
        >
          {{ server.name }}: <span class="font-mono text-xs">{{ server.url }}</span> ({{
            server.transport
          }})
        </li>
      </ul>
    </template>
  </div>
</template>
