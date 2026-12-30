<script setup lang="ts">
import { t } from '~/utils/i18n'
import { saveMedia, setupProblem, type MediaChoice, type Setup } from '~/utils/setup'

type Service = MediaChoice['service']
const { setup, service, busy, captureAccess } = defineProps<{
  setup: Setup
  service: Service
  busy: boolean
  captureAccess: () => AbortSignal | undefined
}>()
const emit = defineEmits<{ saved: [revision: number, access: AbortSignal] }>()
const api = useHub()
const current = computed(() => setup[service])
const url = ref(current.value.url || 'none')
const key = ref('')
watch(url, () => (key.value = ''))
const model = ref(current.value.model)
const voice = ref(current.value.voice)
const price = ref(current.value.price ? String(current.value.price) : '')
const retained = computed(() => current.value.key_set && current.value.url === url.value)
const choices = computed(() => [
  { value: 'none', label: t('setup.noMedia') },
  ...setup.media_urls.map((value) => ({ value, label: value })),
])
const complete = computed(
  () =>
    url.value === 'none' ||
    (setup.media_urls.includes(url.value) &&
      model.value.trim() !== '' &&
      (service === 'transcription' || voice.value.trim() !== '') &&
      (key.value !== '' || retained.value) &&
      Number.isSafeInteger(Number(price.value)) &&
      Number(price.value) > 0),
)
const pending = shallowRef<AbortSignal>()
const working = computed(() => pending.value !== undefined && pending.value === captureAccess())
const problem = ref('')

async function save() {
  if (busy || working.value || !complete.value) return
  const access = captureAccess()
  if (!access) return
  pending.value = access
  problem.value = ''
  const body: MediaChoice =
    url.value === 'none'
      ? { service, enabled: false }
      : {
          service,
          enabled: true,
          url: url.value,
          model: model.value.trim(),
          price: Number(price.value),
          ...(service === 'speech' && { voice: voice.value.trim() }),
          ...(key.value !== '' && { key: key.value }),
        }
  const done = await saveMedia(api, body, access)
  if (pending.value === access) pending.value = undefined
  if (access.aborted) return
  if (!done.ok) return void (problem.value = setupProblem(done))
  key.value = ''
  emit('saved', done.data.revision, access)
}
</script>

<template>
  <form class="max-w-prose space-y-3" :data-test="service" @submit.prevent="save">
    <UFormField :label="t('setup.provider')" :help="t('setup.mediaHelp')">
      <USelect v-model="url" :items="choices" class="w-full" />
    </UFormField>
    <template v-if="url !== 'none'">
      <UFormField :label="t('setup.model')">
        <UInput v-model="model" name="model" class="w-full" />
      </UFormField>
      <UFormField v-if="service === 'speech'" :label="t('setup.voice')">
        <UInput v-model="voice" name="voice" class="w-full" />
      </UFormField>
      <UFormField :label="t('setup.key')" :help="retained ? t('setup.keyKept') : undefined">
        <UInput v-model="key" name="key" type="password" autocomplete="off" class="w-full" />
      </UFormField>
      <UFormField
        :label="t(service === 'speech' ? 'setup.speechPrice' : 'setup.transcriptionPrice')"
      >
        <UInput v-model="price" name="price" type="number" min="1" class="w-full" />
      </UFormField>
    </template>
    <ErrorNote v-if="problem" :text="problem" />
    <UButton type="submit" :loading="working" :disabled="busy || !complete">
      {{ t('setup.saveMedia') }}
    </UButton>
  </form>
</template>
