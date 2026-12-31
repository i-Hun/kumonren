<script setup lang="ts">
import { language, t } from '~/utils/i18n'
import type { components } from '~/types/api'

// `running` is the change of this person that the hub has not answered yet,
// `waits` is true while any change runs.
const props = defineProps<{
  person: components['schemas']['PersonAccess']
  /** Where they sign in, when people come from several providers. */
  issuer?: string
  running?: 'in' | 'out' | 'operator' | 'auditor'
  waits: boolean
  /** For an auditor: the person without a way to change anything. */
  readonly?: boolean
}>()
const emit = defineEmits<{
  letIn: []
  shutOut: []
  operator: [on: boolean]
  auditor: [on: boolean]
}>()

const waiting = computed(() => props.person.access === 'waiting')
const letIn = computed(() => (waiting.value ? t('admin.admit') : t('admin.readmit')))
const askedOn = computed(() =>
  new Date(props.person.first_seen_at).toLocaleDateString(language(), { dateStyle: 'long' }),
)
</script>

<template>
  <li class="flex flex-col gap-2 py-2.5 sm:flex-row sm:items-start sm:gap-3">
    <FaceMark :name="person.name" class="max-sm:hidden" />
    <div class="min-w-0 grow">
      <div class="flex flex-wrap items-center gap-x-2 gap-y-1">
        <strong class="min-w-0 font-semibold wrap-anywhere text-highlighted">{{
          person.name
        }}</strong>
        <!-- Plain words: a badge looks like the button "Shut out" beside it. -->
        <span v-if="person.administrator" class="text-sm">{{ t('admin.adminRole') }}</span>
        <span v-if="person.operator" class="text-sm">{{ t('admin.operatorRole') }}</span>
        <span v-if="person.auditor" class="text-sm">{{ t('admin.auditorRole') }}</span>
        <span
          v-if="person.access === 'shut_out'"
          class="flex items-center gap-1 text-sm text-muted"
        >
          <UIcon name="i-lucide-ban" class="size-4" />{{ t('admin.blocked') }}
        </span>
      </div>
      <p class="text-sm wrap-anywhere text-muted">{{ person.subject }}</p>
      <p v-if="issuer" class="text-sm wrap-anywhere text-muted">{{ issuer }}</p>
      <p v-if="waiting" class="text-sm text-muted">
        {{ t('admin.askedOn') }} <time :datetime="person.first_seen_at">{{ askedOn }}</time>
      </p>
    </div>
    <div v-if="!readonly" class="flex shrink-0 flex-wrap gap-2">
      <SandboxDiagnostics v-if="person.access === 'admitted'" :person="person" />
      <UButton
        v-if="person.access === 'admitted' && !person.administrator"
        color="neutral"
        variant="outline"
        :aria-label="
          person.operator
            ? t('admin.dropOperatorName', { name: person.name })
            : t('admin.makeOperatorName', { name: person.name })
        "
        :loading="running === 'operator'"
        :disabled="waits"
        @click="emit('operator', !person.operator)"
      >
        {{ person.operator ? t('admin.dropOperator') : t('admin.makeOperator') }}
      </UButton>
      <UButton
        v-if="person.access === 'admitted' && !person.administrator"
        color="neutral"
        variant="outline"
        :aria-label="
          person.auditor
            ? t('admin.dropAuditorName', { name: person.name })
            : t('admin.makeAuditorName', { name: person.name })
        "
        :loading="running === 'auditor'"
        :disabled="waits"
        @click="emit('auditor', !person.auditor)"
      >
        {{ person.auditor ? t('admin.dropAuditor') : t('admin.makeAuditor') }}
      </UButton>
      <UButton
        v-if="person.access !== 'admitted'"
        :color="waiting ? 'primary' : 'neutral'"
        :variant="waiting ? 'solid' : 'outline'"
        :aria-label="
          waiting
            ? t('admin.admitName', { name: person.name })
            : t('admin.readmitName', { name: person.name })
        "
        :loading="running === 'in'"
        :disabled="waits"
        @click="emit('letIn')"
      >
        {{ letIn }}
      </UButton>
      <UButton
        v-if="person.access !== 'shut_out'"
        color="neutral"
        variant="outline"
        :aria-label="t('admin.shutName', { name: person.name })"
        :loading="running === 'out'"
        :disabled="waits"
        @click="emit('shutOut')"
      >
        {{ t('admin.shut') }}
      </UButton>
    </div>
  </li>
</template>
