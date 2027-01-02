<script setup lang="ts">
import type { paths } from '~/types/api'
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import { decisionText, noteKey } from '~/utils/policyPreview'

/** What a change of the rules would decide. Nothing here saves anything. */
type Operation = paths['/api/v1/policy-preview']['post']
type Body = Operation['requestBody']['content']['application/json']
type Preview = Operation['responses'][200]['content']['application/json']

const api = useHub()
const people = ref<{ value: string; label: string }[]>([])
const level = ref<'same' | 'full' | 'critical' | 'reversible' | 'read'>('same')
const tool = ref('')
const approvers = ref<string[]>([])
const server = ref('')
const found = shallowRef<Preview>()
const problem = shallowRef<Failure>()
const busy = ref(false)

const levels = computed(() => [
  { value: 'same' as const, label: t('admin.previewSameLevel') },
  { value: 'full' as const, label: t('admin.levelFull') },
  { value: 'critical' as const, label: t('admin.levelCritical') },
  { value: 'reversible' as const, label: t('admin.levelReversible') },
  { value: 'read' as const, label: t('admin.levelRead') },
])
const empty = computed(() => level.value === 'same' && !tool.value.trim() && !server.value.trim())
const changed = computed(() => found.value?.rows.filter((row) => row.changed) ?? [])

// An answer is about the form as it was sent.
watch([level, tool, approvers, server], () => (found.value = undefined), { deep: true })

async function load() {
  const read = await outcome(api.GET('/api/v1/approval-rules'))
  if (read.ok) people.value = read.data.people.map((one) => ({ value: one.id, label: one.name }))
  else problem.value = read
}

async function preview() {
  busy.value = true
  problem.value = undefined
  found.value = undefined
  const body: Body = {}
  if (level.value !== 'same') body.autonomy = level.value
  if (tool.value.trim()) body.rules = [{ tool: tool.value.trim(), approvers: approvers.value }]
  if (server.value.trim()) body.servers = [{ name: server.value.trim(), on: false }]
  const done = await outcome(api.POST('/api/v1/policy-preview', { body }))
  if (done.ok) found.value = done.data
  else problem.value = done
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <PageSection :title="t('admin.previewTitle')">
    <p class="max-w-prose text-sm text-muted">{{ t('admin.previewHint') }}</p>
    <form class="grid max-w-xl gap-3" @submit.prevent="preview">
      <UFormField :label="t('admin.previewLevel')">
        <USelect v-model="level" :items="levels" class="w-full" />
      </UFormField>
      <UFormField :label="t('admin.previewRule')" :help="t('admin.toolHint')">
        <UInput
          v-model="tool"
          name="preview-tool"
          class="w-full font-mono"
          :placeholder="t('admin.toolExample')"
        />
      </UFormField>
      <UFormField :label="t('admin.approvers')" :help="t('admin.previewApproversHint')">
        <USelectMenu
          v-model="approvers"
          multiple
          value-key="value"
          :items="people"
          class="w-full"
          :aria-label="t('admin.previewApprovers')"
        />
      </UFormField>
      <UFormField :label="t('admin.previewServerOff')">
        <UInput v-model="server" name="preview-server" class="w-full font-mono" />
      </UFormField>
      <UButton type="submit" class="justify-self-start" :loading="busy" :disabled="empty">{{
        t('admin.previewRun')
      }}</UButton>
    </form>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <div v-if="found" role="status" class="space-y-2 text-sm">
      <p>{{ t('admin.previewCount', { total: found.rows.length, changed: changed.length }) }}</p>
      <p v-for="one in found.gaps" :key="`${one.gap} ${one.tool}`" class="text-muted">
        {{ t(noteKey('gap', one.gap), { tool: one.tool ?? '' }) }}
      </p>
      <ul v-if="changed.length" class="divide-y divide-default border-y border-default">
        <li v-for="(row, index) in changed" :key="index" class="py-2">
          <p class="wrap-anywhere text-highlighted">
            <template v-if="row.tool">
              <span class="font-mono text-xs">{{ row.tool }}</span>, {{ row.person?.name
              }}<template v-if="row.team">, {{ row.team }}</template>
            </template>
            <template v-else>{{ t('admin.previewHidden') }}</template>
          </p>
          <p class="wrap-anywhere text-muted">
            {{ t('admin.previewNow', { decision: decisionText(row.before) }) }}
          </p>
          <p class="wrap-anywhere">
            {{ t('admin.previewThen', { decision: decisionText(row.after) }) }}
          </p>
          <p v-for="one in row.after.missing" :key="one" class="text-muted">
            {{ t(noteKey('missing', one)) }}
          </p>
        </li>
      </ul>
    </div>
  </PageSection>
</template>
