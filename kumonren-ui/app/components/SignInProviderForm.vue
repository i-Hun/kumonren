<script setup lang="ts">
import { t } from '~/utils/i18n'
import { signInProblem, type SignInProvider } from '~/utils/signInSettings'

const { provider = undefined } = defineProps<{
  /** Without it the form adds one. */
  provider?: SignInProvider
}>()
const emit = defineEmits<{ saved: []; cancel: [] }>()
const api = useHub()

const form = reactive({
  name: provider?.name ?? '',
  label: provider?.label ?? '',
  issuer: provider?.issuer ?? '',
  client_id: provider?.client_id ?? '',
  client_secret: '',
  scopes: provider?.scopes ?? 'offline_access',
  params: provider?.params ?? '',
  required_claim: provider?.required_claim ?? '',
  admits_everybody: provider?.admits_everybody ?? false,
  enabled: provider?.enabled ?? true,
})
const busy = ref(false)
const problem = ref('')

async function save() {
  if (busy.value) return
  busy.value = true
  problem.value = ''
  const { name, client_secret, ...settings } = form
  const done = await outcome(
    api.PUT('/api/v1/sign-in-providers/{name}', {
      params: { path: { name: name.trim() } },
      body: {
        ...settings,
        client_secret: client_secret === '' ? null : client_secret,
        revision: provider?.revision ?? null,
      },
    }),
  )
  busy.value = false
  if (done.ok) emit('saved')
  else problem.value = signInProblem(done)
}
</script>

<template>
  <form class="grid max-w-xl gap-3" @submit.prevent="save">
    <template v-if="!provider">
      <UFormField :label="t('signIn.name')" :help="t('signIn.nameHint')" required>
        <UInput
          v-model="form.name"
          name="name"
          required
          pattern="[a-z0-9][a-z0-9\-]*"
          maxlength="40"
          class="w-full"
        />
      </UFormField>
      <UFormField :label="t('signIn.issuer')" :help="t('signIn.issuerHint')" required>
        <UInput v-model="form.issuer" name="issuer" type="url" required class="w-full" />
      </UFormField>
    </template>
    <UFormField :label="t('signIn.label')" :help="t('signIn.labelHint')" required>
      <UInput v-model="form.label" name="label" required maxlength="60" class="w-full" />
    </UFormField>
    <UFormField :label="t('signIn.clientId')" required>
      <UInput v-model="form.client_id" name="client-id" required class="w-full" />
    </UFormField>
    <UFormField
      :label="t('signIn.clientSecret')"
      :help="provider ? t('signIn.secretKept') : undefined"
      :required="!provider"
    >
      <UInput
        v-model="form.client_secret"
        name="client-secret"
        type="password"
        autocomplete="off"
        :required="!provider"
        class="w-full"
      />
    </UFormField>
    <UCheckbox
      :model-value="form.enabled"
      :label="t('signIn.enabled')"
      :description="t('signIn.enabledHint')"
      @update:model-value="form.enabled = $event === true"
    />
    <UCheckbox
      :model-value="form.admits_everybody"
      :label="t('signIn.admits')"
      :description="t('signIn.admitsHint')"
      @update:model-value="form.admits_everybody = $event === true"
    />
    <details>
      <summary class="cursor-pointer font-medium">{{ t('signIn.more') }}</summary>
      <div class="mt-3 grid gap-3">
        <UFormField :label="t('signIn.requiredClaim')" :help="t('signIn.requiredClaimHint')">
          <UInput v-model="form.required_claim" name="required-claim" class="w-full" />
        </UFormField>
        <UFormField :label="t('signIn.scopes')" :help="t('signIn.scopesHint')">
          <UInput v-model="form.scopes" name="scopes" class="w-full" />
        </UFormField>
        <UFormField :label="t('signIn.params')" :help="t('signIn.paramsHint')">
          <UInput v-model="form.params" name="params" class="w-full" />
        </UFormField>
      </div>
    </details>
    <ErrorNote v-if="problem" :text="problem" />
    <div class="flex flex-wrap gap-2">
      <UButton type="submit" :loading="busy">{{ t('signIn.save') }}</UButton>
      <UButton color="neutral" variant="outline" @click="emit('cancel')">
        {{ t('signIn.cancel') }}
      </UButton>
    </div>
  </form>
</template>
