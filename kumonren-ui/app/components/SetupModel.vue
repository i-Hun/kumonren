<script setup lang="ts">
import { t } from '~/utils/i18n'
import { dollarInput, parseDollars } from '~/utils/money'
import {
  checkModel,
  checkText,
  presets,
  saveModel,
  setupProblem,
  type Candidate,
  type Setup,
} from '~/utils/setup'

const { setup, busy, captureAccess } = defineProps<{
  setup: Setup
  busy: boolean
  captureAccess: () => AbortSignal | undefined
}>()
const emit = defineEmits<{ saved: [revision: number, access: AbortSignal] }>()
const api = useHub()

const numbers = [
  'context_tokens',
  'max_output_tokens',
  'timeout_seconds',
  'budget_micro',
  'turn_limit_micro',
] as const
const labels = computed(() => ({
  context_tokens: t('setup.contextTokens'),
  max_output_tokens: t('setup.maxOutputTokens'),
  timeout_seconds: t('setup.timeoutSeconds'),
  budget_micro: t('setup.budget'),
  turn_limit_micro: t('setup.turnLimit'),
}))
const help = computed<Record<string, string>>(() => ({
  turn_limit_micro: t('setup.turnLimitHelp'),
  ...(setup.budget_limit_micro !== null && {
    budget_micro: t('setup.budgetLimit', { limit: setup.budget_limit_micro }),
  }),
}))
const choices = computed(() => [
  ...presets.map(({ id, name }) => ({ value: id as string, label: name })),
  { value: 'other', label: t('setup.otherProvider') },
])
const profiles = computed(() => [
  { value: 'guided', label: t('setup.guided') },
  { value: 'free', label: t('setup.free') },
])

// The stand-in of an installation without a model is nothing to start from.
const url = ref(setup.connected ? setup.model.url : '')
const model = ref(setup.connected ? setup.model.model : '')
const key = ref('')
const profile = ref(setup.model.profile === 'free' ? 'free' : 'guided')
const values = reactive(
  Object.fromEntries(numbers.map((name) => [name, String(setup.model[name] ?? '')])),
)
// Dollars per million tokens. Only the connected model has prices already: those
// of another one are typed, never guessed.
const kept = () =>
  setup.connected && url.value === setup.model.url && model.value === setup.model.model
const prices = reactive({ input_price: '', output_price: '' })
const priceNames = ['input_price', 'output_price'] as const
const priceLabels = computed(() => ({
  input_price: t('providers.inputPrice'),
  output_price: t('providers.outputPrice'),
}))
watch(
  () => kept(),
  (same) => {
    for (const name of priceNames) prices[name] = same ? dollarInput(setup.model[name]) : ''
  },
  { immediate: true },
)
const preset = computed({
  get: () => presets.find((one) => one.url === url.value)?.id ?? 'other',
  set: (id: string) => (url.value = presets.find((one) => one.id === id)?.url ?? ''),
})
const pending = shallowRef<AbortSignal>()
const working = computed(() => pending.value !== undefined && pending.value === captureAccess())
const problem = ref('')
const answered = ref(false)
const complete = computed(
  () =>
    url.value.trim() !== '' &&
    model.value.trim() !== '' &&
    priceNames.every((name) => parseDollars(String(prices[name])) !== null),
)

function candidate(): Candidate {
  const given: Candidate = {
    url: url.value.trim(),
    model: model.value.trim(),
    profile: profile.value as 'guided' | 'free',
  }
  // Ollama asks for no key, the hub for some value.
  const secret = key.value || (preset.value === 'ollama' ? 'ollama' : '')
  if (secret) given.key = secret
  for (const name of numbers) {
    const value = String(values[name]).trim()
    // Left out, a stored limit stays, also one that the installation caps now.
    if (name === 'turn_limit_micro' && value === String(setup.model[name] ?? '')) continue
    if (value !== '') given[name] = Number(value)
    // Without one, the budgets limit a turn.
    else if (name === 'turn_limit_micro') given[name] = null
  }
  for (const name of priceNames) {
    const value = parseDollars(String(prices[name]))
    if (value !== null) given[name] = value
  }
  return given
}

async function check() {
  if (working.value || busy || !complete.value) return
  const access = captureAccess()
  if (!access) return
  pending.value = access
  problem.value = ''
  answered.value = false
  const done = await checkModel(api, candidate(), access)
  if (pending.value === access) pending.value = undefined
  if (access.aborted) return
  if (!done.ok) problem.value = setupProblem(done)
  else if (done.data.ok) answered.value = true
  else problem.value = checkText(done.data.category, done.data.detail)
}

async function save() {
  if (working.value || busy || !complete.value) return
  const access = captureAccess()
  if (!access) return
  pending.value = access
  problem.value = ''
  answered.value = false
  const done = await saveModel(api, candidate(), access)
  if (pending.value === access) pending.value = undefined
  if (access.aborted) return
  if (!done.ok) return void (problem.value = setupProblem(done))
  key.value = ''
  emit('saved', done.data.revision, access)
}
</script>

<template>
  <form class="max-w-prose space-y-3" data-test="model" @submit.prevent="save">
    <UFormField :label="t('setup.provider')">
      <USelect v-model="preset" :items="choices" class="w-full" />
    </UFormField>
    <UFormField :label="t('setup.url')">
      <UInput v-model="url" name="url" type="url" class="w-full" />
    </UFormField>
    <UFormField :label="t('setup.key')" :help="setup.key_set ? t('setup.keyKept') : undefined">
      <UInput v-model="key" name="key" type="password" autocomplete="off" class="w-full" />
    </UFormField>
    <UFormField :label="t('setup.model')">
      <UInput v-model="model" name="model" class="w-full" />
    </UFormField>
    <UFormField v-for="name in priceNames" :key="name" :label="priceLabels[name]">
      <UInput v-model="prices[name]" :name="name" inputmode="decimal" class="w-full" />
    </UFormField>
    <p class="text-sm text-muted">{{ t('setup.freeHint') }}</p>
    <details>
      <summary class="cursor-pointer font-medium">{{ t('setup.advanced') }}</summary>
      <div class="mt-3 space-y-3">
        <p class="text-sm text-muted">{{ t('setup.pricesHint') }}</p>
        <UFormField :label="t('setup.profile')">
          <USelect v-model="profile" :items="profiles" class="w-full" />
        </UFormField>
        <UFormField v-for="name in numbers" :key="name" :label="labels[name]" :help="help[name]">
          <UInput v-model="values[name]" :name="name" type="number" min="1" class="w-full" />
        </UFormField>
      </div>
    </details>
    <ErrorNote v-if="problem" :text="problem" />
    <p v-if="answered" role="status">{{ t('setup.answered') }}</p>
    <div class="flex flex-wrap gap-2">
      <UButton
        color="neutral"
        variant="outline"
        data-test="check"
        :loading="working"
        :disabled="busy || !complete"
        @click="check"
      >
        {{ t('setup.check') }}
      </UButton>
      <UButton type="submit" :loading="working" :disabled="busy || !complete">
        {{ t('setup.save') }}
      </UButton>
    </div>
  </form>
</template>
