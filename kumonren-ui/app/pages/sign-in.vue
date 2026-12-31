<script setup lang="ts">
import { t } from '~/utils/i18n'
import { signInProblem, signInState, type SignInSettings } from '~/utils/signInSettings'
import type { Failure } from '~/utils/outcome'

const api = useHub()
const session = useSessionStore()
const found = shallowRef<SignInSettings>()
const problem = shallowRef<Failure>()
/** The provider whose form is open, `''` for a new one. */
const open = ref<string>()
const removing = ref<string>()
const busy = ref(false)

async function load() {
  if (!session.administrator) return
  const read = await outcome(api.GET('/api/v1/sign-in-settings'))
  if (read.ok) found.value = read.data
  else problem.value = read
}

async function changed() {
  open.value = undefined
  removing.value = undefined
  problem.value = undefined
  await load()
}

async function remove(name: string) {
  busy.value = true
  problem.value = undefined
  const done = await outcome(
    api.DELETE('/api/v1/sign-in-providers/{name}', { params: { path: { name } } }),
  )
  if (done.ok || done.status === 404) await changed()
  else problem.value = done
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('signIn.title')">
    <p v-if="!session.administrator">{{ t('signIn.admin') }}</p>
    <template v-else>
      <section class="space-y-3">
        <p class="max-w-prose">{{ t('signIn.intro') }}</p>
        <p v-if="found && !found.vault" role="status" class="max-w-prose">
          {{ t('errors.key_closed') }}
        </p>
        <ErrorNote
          v-if="problem"
          :text="signInProblem(problem)"
          :actions="[{ label: t('chat.readAgain'), onClick: changed }]"
        />
      </section>

      <template v-if="found">
        <PageSection :title="t('signIn.main')">
          <p class="font-mono text-sm wrap-anywhere">{{ found.issuer }}</p>
          <p class="max-w-prose text-sm text-muted">{{ t('signIn.mainHint') }}</p>
        </PageSection>

        <PageSection :title="t('signIn.list')">
          <div v-if="found.callback" class="max-w-xl space-y-1">
            <p class="text-sm font-medium">{{ t('signIn.callback') }}</p>
            <CopiedValue :label="t('signIn.callback')" :value="found.callback" />
          </div>
          <p v-if="!found.providers.length">{{ t('signIn.none') }}</p>
          <ul
            v-else
            :aria-label="t('signIn.list')"
            class="divide-y divide-default border-y border-default"
          >
            <li v-for="provider in found.providers" :key="provider.name" class="space-y-3 py-2.5">
              <div class="flex flex-wrap items-center gap-2 text-sm">
                <div class="min-w-0 basis-full space-y-1 wrap-anywhere">
                  <h3 class="text-base font-semibold text-highlighted">{{ provider.label }}</h3>
                  <p class="font-mono">{{ provider.issuer }}</p>
                  <p class="text-muted">
                    {{ provider.enabled ? t('signIn.on') : t('signIn.off') }} ·
                    {{ provider.admits_everybody ? t('signIn.everybody') : t('signIn.byApproval') }}
                  </p>
                </div>
                <ErrorNote
                  v-if="signInState(provider)"
                  quiet
                  :text="signInState(provider)"
                  class="basis-full"
                />
                <UButton
                  color="neutral"
                  variant="outline"
                  :aria-label="t('signIn.changeNamed', { name: provider.label })"
                  :aria-expanded="open === provider.name"
                  @click="open = open === provider.name ? undefined : provider.name"
                >
                  {{ t('signIn.change') }}
                </UButton>
                <UButton
                  v-if="removing !== provider.name"
                  color="neutral"
                  variant="outline"
                  :aria-label="t('signIn.removeNamed', { name: provider.label })"
                  @click="removing = provider.name"
                >
                  {{ t('signIn.remove') }}
                </UButton>
              </div>
              <div v-if="removing === provider.name" class="space-y-2 text-sm">
                <p class="max-w-prose">{{ t('signIn.removeHint') }}</p>
                <div class="flex flex-wrap gap-2">
                  <UButton color="error" :loading="busy" @click="remove(provider.name)">
                    {{ t('signIn.removeNow') }}
                  </UButton>
                  <UButton color="neutral" variant="outline" @click="removing = undefined">
                    {{ t('signIn.cancel') }}
                  </UButton>
                </div>
              </div>
              <SignInProviderForm
                v-if="open === provider.name"
                :provider="provider"
                @saved="changed"
                @cancel="open = undefined"
              />
            </li>
          </ul>
          <UButton
            v-if="open !== ''"
            color="neutral"
            variant="outline"
            icon="i-lucide-plus"
            @click="open = ''"
          >
            {{ t('signIn.add') }}
          </UButton>
        </PageSection>

        <PageSection v-if="open === ''" :title="t('signIn.newOne')">
          <SignInProviderForm @saved="changed" @cancel="open = undefined" />
        </PageSection>

        <PageSection :title="t('signIn.directory')">
          <DirectorySettings :directory="found.directory" @changed="load" />
        </PageSection>
      </template>
    </template>
  </ScrollPage>
</template>
