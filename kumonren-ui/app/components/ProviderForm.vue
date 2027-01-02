<script setup lang="ts">
import { t } from '~/utils/i18n'
import {
  addresses,
  emptyModel,
  followPrices,
  kindName,
  kinds,
  markCache,
  marksCache,
  modelPrices,
  needed,
  optional,
  providerChange,
  providerForm,
  signInOf,
  wrongNumber,
  type ModelForm,
  type ModelProvider,
} from '~/utils/modelProviders'
import { checkText } from '~/utils/setup'

const { provider = undefined, gateway } = defineProps<{
  /** Without it the form adds one. */
  provider?: ModelProvider
  gateway: boolean
}>()
const emit = defineEmits<{ saved: []; cancel: [] }>()
const api = useHub()

const form = reactive(providerForm(provider))
// Of the reactive models, so that a changed price is drawn.
const prices = modelPrices(provider, form)
watch(
  () => [form.kind, form.address, form.region, form.project, ...form.models.map((one) => one.name)],
  () => followPrices(form, prices),
)
const uses = computed(() => kinds[form.kind])
const signIn = computed(() => signInOf(form))
const choices = computed(() =>
  (Object.keys(kinds) as (keyof typeof kinds)[]).map((value) => ({
    value,
    label: kindName(value),
    // These the hub asks itself.
    disabled: !gateway && value !== 'openai' && value !== 'anthropic',
  })),
)
const signIns = computed(() => [
  { value: 'key' as const, label: t('providers.key') },
  { value: 'role' as const, label: t('providers.role') },
])
const roleHint = computed(
  () =>
    ({
      bedrock: t('providers.roleAws'),
      azure: t('providers.roleAzure'),
      vertex: t('providers.roleGoogle'),
    })[form.kind as 'bedrock' | 'azure' | 'vertex'],
)
const labels = computed(() => ({
  context_tokens: t('providers.contextTokens'),
  max_output_tokens: t('providers.maxOutputTokens'),
  input_price: t('providers.inputPrice'),
  output_price: t('providers.outputPrice'),
  cached_input_price: t('providers.cachedInputPrice'),
  cache_write_price: t('providers.cacheWritePrice'),
  image_tokens: t('providers.imageTokens'),
  timeout_seconds: t('providers.timeoutSeconds'),
  turn_limit_micro: t('providers.turnLimit'),
  turn_request_limit: t('providers.turnRequests'),
}))
const profiles = computed(() => [
  { value: 'free' as const, label: t('setup.free') },
  { value: 'guided' as const, label: t('setup.guided') },
])

const busy = ref<'save' | ModelForm>()
const problem = ref('')
/** What the last test of each model said. */
const answers = ref(new Map<ModelForm, string>())
const complete = computed(
  () => form.name.trim() !== '' && form.models.every((model) => model.name.trim() !== ''),
)
const path = computed(() => ({ path: { name: form.name.trim() } }))

// An address that nobody typed follows the kind.
watch(
  () => form.kind,
  (kind, before) => {
    if (['', addresses[before]].includes(form.address)) form.address = addresses[kind] ?? ''
  },
)
// An answer is about the form as it was.
watch(form, () => answers.value.clear())

function ready() {
  problem.value = ''
  const wrong = wrongNumber(form)
  if (wrong)
    problem.value = t('providers.wrongNumber', {
      field: labels.value[wrong.field],
      model: wrong.model.name,
    })
  return !wrong && !busy.value
}

function add() {
  form.models.push(emptyModel())
}

async function test(model: ModelForm) {
  if (!ready()) return
  busy.value = model
  const body = providerChange(form, provider?.revision ?? null, model)
  const done = await outcome(
    api.POST('/api/v1/model-providers/{name}/check', { params: path.value, body }),
  )
  busy.value = undefined
  if (!done.ok) problem.value = problemText(done)
  else
    answers.value.set(
      model,
      done.data.ok ? t('providers.answered') : checkText(done.data.category, done.data.detail),
    )
}

async function save() {
  if (!complete.value || !ready()) return
  busy.value = 'save'
  const body = providerChange(form, provider?.revision ?? null)
  const done = await outcome(
    api.PUT('/api/v1/model-providers/{name}', { params: path.value, body }),
  )
  busy.value = undefined
  if (done.ok) emit('saved')
  else problem.value = problemText(done)
}
</script>

<template>
  <form class="grid max-w-xl gap-3" @submit.prevent="save">
    <UFormField v-if="!provider" :label="t('providers.name')" :help="t('providers.nameHint')">
      <UInput v-model="form.name" name="name" pattern="[a-z0-9][a-z0-9-]*" class="w-full" />
    </UFormField>
    <UFormField :label="t('providers.kind')">
      <USelect v-model="form.kind" :items="choices" class="w-full" />
    </UFormField>
    <UFormField
      v-if="uses.address"
      :label="t('providers.address')"
      :help="
        form.kind === 'azure'
          ? t('providers.addressAzure')
          : t('providers.addressHint', { example: addresses[form.kind]! })
      "
    >
      <UInput v-model="form.address" name="address" type="url" class="w-full" />
    </UFormField>
    <UFormField v-if="uses.project" :label="t('providers.project')">
      <UInput v-model="form.project" name="project" class="w-full" />
    </UFormField>
    <UFormField v-if="uses.region" :label="t('providers.region')">
      <UInput v-model="form.region" name="region" class="w-full" />
    </UFormField>
    <UFormField v-if="uses.key && uses.role" :label="t('providers.signIn')">
      <USelect v-model="form.signIn" :items="signIns" class="w-full" />
    </UFormField>
    <UFormField
      v-if="signIn === 'key'"
      :label="t('providers.key')"
      :help="provider && provider.role === null ? t('providers.keyKept') : undefined"
    >
      <UInput v-model="form.key" name="key" type="password" autocomplete="off" class="w-full" />
    </UFormField>
    <template v-else>
      <p class="text-sm text-muted">{{ roleHint }}</p>
      <UFormField
        v-if="form.kind === 'bedrock'"
        :label="t('providers.roleArn')"
        :help="t('providers.roleExample')"
      >
        <UInput v-model="form.role" name="role" class="w-full font-mono" />
      </UFormField>
    </template>

    <fieldset
      v-for="(model, index) in form.models"
      :key="index"
      class="min-w-0 space-y-3 border-t border-default pt-3"
    >
      <legend class="sr-only">{{ t('providers.modelNumber', { n: index + 1 }) }}</legend>
      <UFormField :label="t('providers.model')" :help="t('providers.modelHint')">
        <UInput v-model="model.name" :name="`model-${index}`" class="w-full" />
      </UFormField>
      <div class="grid gap-3 sm:grid-cols-2">
        <UFormField v-for="field in needed" :key="field" :label="labels[field]">
          <UInput
            v-model="model[field]"
            :name="`${field}-${index}`"
            inputmode="decimal"
            class="w-full"
          />
        </UFormField>
      </div>
      <p class="text-sm text-muted">{{ t('setup.freeHint') }}</p>
      <details>
        <summary class="cursor-pointer font-medium">{{ t('providers.more') }}</summary>
        <div class="mt-3 grid gap-3 sm:grid-cols-2">
          <UFormField :label="t('setup.profile')">
            <USelect v-model="model.profile" :items="profiles" class="w-full" />
          </UFormField>
          <UFormField :label="t('providers.effort')">
            <UInput v-model="model.reasoning_effort" :name="`effort-${index}`" class="w-full" />
          </UFormField>
          <UCheckbox
            :model-value="marksCache(form.kind, model)"
            class="sm:col-span-2"
            :label="t('providers.cacheMarks')"
            :description="
              form.kind === 'anthropic' ? t('providers.cacheOwn') : t('providers.cacheHint')
            "
            @update:model-value="markCache(form.kind, model, $event === true)"
          />
          <UFormField v-for="field in optional" :key="field" :label="labels[field]">
            <UInput
              v-model="model[field]"
              :name="`${field}-${index}`"
              inputmode="decimal"
              class="w-full"
            />
          </UFormField>
        </div>
      </details>
      <p v-if="answers.get(model)" role="status">{{ answers.get(model) }}</p>
      <div class="flex flex-wrap gap-2">
        <UButton
          color="neutral"
          variant="outline"
          :loading="busy === model"
          :disabled="!form.name.trim() || !model.name.trim() || !!busy"
          @click="test(model)"
        >
          {{ t('providers.test') }}
        </UButton>
        <UButton
          v-if="form.models.length > 1"
          color="neutral"
          variant="ghost"
          @click="form.models.splice(index, 1)"
        >
          {{ t('providers.removeModel') }}
        </UButton>
      </div>
    </fieldset>
    <div>
      <UButton color="neutral" variant="outline" icon="i-lucide-plus" @click="add">
        {{ t('providers.addModel') }}
      </UButton>
    </div>
    <ErrorNote v-if="problem" :text="problem" />
    <div class="flex flex-wrap gap-2">
      <UButton type="submit" :loading="busy === 'save'" :disabled="!complete || !!busy">
        {{ t('providers.save') }}
      </UButton>
      <UButton color="neutral" variant="outline" @click="emit('cancel')">
        {{ t('providers.cancel') }}
      </UButton>
    </div>
  </form>
</template>
