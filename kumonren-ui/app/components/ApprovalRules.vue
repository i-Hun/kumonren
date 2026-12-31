<script setup lang="ts">
import type { paths } from '~/types/api'
import { t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'

type Rules = paths['/api/v1/approval-rules']['get']['responses'][200]['content']['application/json']

/** An auditor sees the rules and changes none. */
defineProps<{ readonly?: boolean }>()
const api = useHub()
const found = ref<Rules>()
const tool = ref('')
const approvers = ref<string[]>([])
/** The approver that is not a person; the hub knows it by this id. */
const automatic = 'automatic:review'
const reviewed = ref<boolean | 'indeterminate'>(false)
const problem = shallowRef<Failure>()
const busy = ref(false)

const people = computed(() =>
  (found.value?.people ?? []).map((one) => ({ value: one.id, label: one.name })),
)

async function load() {
  const read = await outcome(api.GET('/api/v1/approval-rules'))
  if (read.ok) found.value = read.data
  else problem.value = read
}

/** No approvers takes the rule away. */
async function write(name: string, ids: string[]) {
  busy.value = true
  problem.value = undefined
  const done = await outcome(
    api.PUT('/api/v1/approval-rules', { body: { tool: name, approvers: ids } }),
  )
  if (!done.ok) problem.value = done
  else if (ids.length) {
    tool.value = ''
    approvers.value = []
    reviewed.value = false
  }
  await load()
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <PageSection :title="t('admin.rulesTitle')">
    <p class="max-w-prose text-sm text-muted">{{ t('admin.rulesHint') }}</p>
    <p v-if="found && !found.rules.length">{{ t('admin.noRules') }}</p>
    <ul
      v-else-if="found"
      :aria-label="t('admin.rules')"
      class="divide-y divide-default border-y border-default text-sm"
    >
      <li
        v-for="rule in found.rules"
        :key="rule.tool"
        class="flex flex-wrap items-center gap-2 py-2"
      >
        <div class="mr-auto min-w-0">
          <p class="font-mono text-xs wrap-anywhere text-highlighted">{{ rule.tool }}</p>
          <p class="wrap-anywhere text-muted">
            {{
              rule.approvers
                .map((one) => (one.id === automatic ? t('admin.automatic') : one.name))
                .join(', ')
            }}
          </p>
        </div>
        <UButton
          v-if="!readonly"
          size="xs"
          color="neutral"
          variant="outline"
          :disabled="busy"
          @click="write(rule.tool, [])"
        >
          {{ t('admin.remove') }}
        </UButton>
      </li>
    </ul>
    <form
      v-if="!readonly"
      class="grid max-w-xl gap-3"
      @submit.prevent="
        write(tool.trim(), reviewed === true ? [...approvers, automatic] : approvers)
      "
    >
      <UFormField :label="t('admin.tool')" :help="t('admin.toolHint')">
        <UInput v-model="tool" class="w-full font-mono" :placeholder="t('admin.toolExample')" />
      </UFormField>
      <UFormField :label="t('admin.approvers')">
        <USelectMenu
          v-model="approvers"
          multiple
          value-key="value"
          :items="people"
          class="w-full"
          :aria-label="t('admin.approvers')"
        />
      </UFormField>
      <UCheckbox
        v-model="reviewed"
        :label="t('admin.automatic')"
        :description="t('admin.automaticHint')"
      />
      <UButton
        type="submit"
        class="justify-self-start"
        :loading="busy"
        :disabled="!tool.trim() || !approvers.length"
        >{{ t('admin.saveRule') }}</UButton
      >
    </form>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
  </PageSection>
</template>
