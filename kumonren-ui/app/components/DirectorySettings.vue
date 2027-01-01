<script setup lang="ts">
import { dateTime } from '~/utils/dateTime'
import { t } from '~/utils/i18n'
import { entries, signInProblem, type DirectorySettings } from '~/utils/signInSettings'

const { directory } = defineProps<{ directory: DirectorySettings }>()
const emit = defineEmits<{ changed: [] }>()
const api = useHub()

const form = reactive({ claim: '', groups: '', allowed: '' })
// A new key loads the directory again. What was typed stays until the settings
// themselves are other ones.
watch(
  () => directory.revision,
  () => {
    form.claim = directory.claim
    form.groups = directory.role_groups.join('\n')
    form.allowed = directory.allowed_groups.join('\n')
  },
  { immediate: true },
)
const address = computed(() => `${window.location.origin}/scim/v2`)
const busy = ref<string>()
const problem = ref('')
const saved = ref(false)
/** Shown once, until the page is left. */
const made = ref('')
const removing = ref<string>()

async function run(what: string, work: () => Promise<string | undefined>) {
  if (busy.value) return
  busy.value = what
  problem.value = ''
  saved.value = false
  problem.value = (await work()) ?? ''
  busy.value = undefined
}

const save = (own: boolean) =>
  run(own ? 'save' : 'reset', async () => {
    const settings = own
      ? {
          claim: form.claim.trim(),
          role_groups: entries(form.groups),
          allowed_groups: entries(form.allowed),
        }
      : null
    const body = { settings, revision: directory.revision }
    const done = await outcome(api.PUT('/api/v1/directory-settings', { body }))
    if (!done.ok) return signInProblem(done)
    saved.value = true
    emit('changed')
  })

const makeKey = () =>
  run('key', async () => {
    const done = await outcome(api.POST('/api/v1/directory-keys'))
    if (!done.ok) return signInProblem(done)
    made.value = done.data.key
    emit('changed')
  })

const removeKey = (id: string) =>
  run(id, async () => {
    const done = await outcome(
      api.DELETE('/api/v1/directory-keys/{id}', { params: { path: { id } } }),
    )
    if (!done.ok && done.status !== 404) return signInProblem(done)
    removing.value = undefined
    emit('changed')
  })
</script>

<template>
  <div class="space-y-5">
    <p class="max-w-prose text-sm text-muted">{{ t('signIn.directoryHint') }}</p>
    <p v-if="!directory.on" class="max-w-prose">{{ t('signIn.directoryOff') }}</p>
    <div class="max-w-xl space-y-1">
      <p class="text-sm font-medium">{{ t('signIn.address') }}</p>
      <CopiedValue :label="t('signIn.address')" :value="address" />
    </div>

    <div class="space-y-3">
      <h3 class="font-semibold text-highlighted">{{ t('signIn.keys') }}</h3>
      <p v-if="directory.configured_keys" class="text-sm text-muted">
        {{ t('signIn.operatorKeys', { n: directory.configured_keys }, directory.configured_keys) }}
      </p>
      <p v-if="!directory.keys.length && !directory.configured_keys">{{ t('signIn.noKeys') }}</p>
      <ul v-if="directory.keys.length" class="divide-y divide-default border-y border-default">
        <li
          v-for="key in directory.keys"
          :key="key.id"
          class="flex flex-wrap items-center gap-2 py-2.5 text-sm"
        >
          <span class="font-mono">{{ key.id.slice(0, 8) }}</span>
          <span class="grow text-muted">
            {{ t('signIn.keyMade', { when: dateTime(key.created_at) }) }}
          </span>
          <UButton
            v-if="removing !== key.id"
            color="neutral"
            variant="outline"
            @click="removing = key.id"
          >
            {{ t('signIn.removeKey') }}
          </UButton>
          <template v-else>
            <UButton color="error" :loading="busy === key.id" @click="removeKey(key.id)">
              {{ t('signIn.removeKeyNow') }}
            </UButton>
            <UButton color="neutral" variant="outline" @click="removing = undefined">
              {{ t('signIn.cancel') }}
            </UButton>
          </template>
        </li>
      </ul>
      <div v-if="made" class="max-w-xl space-y-1">
        <p role="status">{{ t('signIn.keyOnce') }}</p>
        <CopiedValue :label="t('signIn.keyLabel')" :value="made" />
      </div>
      <UButton
        color="neutral"
        variant="outline"
        icon="i-lucide-plus"
        :loading="busy === 'key'"
        @click="makeKey"
      >
        {{ t('signIn.newKey') }}
      </UButton>
    </div>

    <form class="grid max-w-xl gap-3" @submit.prevent="save(true)">
      <p class="text-sm text-muted">
        {{ directory.revision === null ? t('signIn.fromOperator') : t('signIn.fromHere') }}
      </p>
      <UFormField :label="t('signIn.allowedGroups')" :help="t('signIn.allowedGroupsHint')">
        <UTextarea
          v-model="form.allowed"
          name="allowed-groups"
          :rows="3"
          autoresize
          class="w-full"
        />
      </UFormField>
      <UFormField :label="t('signIn.roleGroups')" :help="t('signIn.roleGroupsHint')">
        <UTextarea v-model="form.groups" name="role-groups" :rows="3" autoresize class="w-full" />
      </UFormField>
      <UFormField :label="t('signIn.claim')" :help="t('signIn.claimHint')">
        <UInput v-model="form.claim" name="claim" required class="w-full" />
      </UFormField>
      <ErrorNote v-if="problem" :text="problem" />
      <p v-if="saved" role="status">{{ t('signIn.saved') }}</p>
      <div class="flex flex-wrap gap-2">
        <UButton type="submit" :loading="busy === 'save'">{{ t('signIn.save') }}</UButton>
        <UButton
          v-if="directory.revision !== null"
          color="neutral"
          variant="outline"
          :loading="busy === 'reset'"
          @click="save(false)"
        >
          {{ t('signIn.useOperator') }}
        </UButton>
      </div>
    </form>
  </div>
</template>
