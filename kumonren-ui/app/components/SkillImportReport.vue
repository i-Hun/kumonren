<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { SkillImport } from '~/utils/skillImport'

/** What one import brought. The drafts may have moved on since. */
defineProps<{ imported: SkillImport }>()

const session = useSessionStore()
</script>

<template>
  <div class="space-y-3 text-sm">
    <p class="wrap-anywhere text-muted">
      {{ imported.source.kind === 'git' ? t('library.commit') : t('library.archiveHash') }}
      <span class="font-mono text-xs">{{
        imported.source.kind === 'git' ? imported.source.commit : imported.source.package_sha256
      }}</span>
    </p>
    <p v-if="!imported.skills.length">{{ t('library.noDraft') }}</p>
    <template v-else>
      <p>{{ t('library.draftsHelp') }}</p>
      <ul :aria-label="t('library.drafts')" class="divide-y divide-default border-y border-default">
        <li v-for="skill in imported.skills" :key="skill.name" class="py-2 wrap-anywhere">
          <ULink
            :to="skillPage(imported.scope, skill.name, `/versions/${skill.version}`)"
            class="font-semibold"
            >{{ skill.name }}</ULink
          >
          <span class="ml-2 text-muted">{{
            t('library.importVersion', { version: numberText(skill.version) })
          }}</span>
        </li>
      </ul>
    </template>
    <template v-if="imported.left_out.length">
      <p>{{ t('library.leftOutLabel') }}</p>
      <SkillLeftOut :entries="imported.left_out" />
    </template>
    <template v-if="imported.mcp_servers.length">
      <p>
        {{ t('library.mcpHelp') }}
        <ULink v-if="session.administrator" to="/mcp-servers">{{ t('library.toolServers') }}</ULink>
        <template v-else>{{ t('library.toolServers') }}</template>.
      </p>
      <ul :aria-label="t('library.mcpServers')" class="space-y-1">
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
