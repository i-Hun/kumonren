<script setup lang="ts">
import type { paths } from '~/types/api'
import { t } from '~/utils/i18n'
import { kindName, providerState } from '~/utils/modelProviders'
import type { Failure } from '~/utils/outcome'

type Found =
  paths['/api/v1/model-providers']['get']['responses'][200]['content']['application/json']

const api = useHub()
const chat = useChatStore()
const session = useSessionStore()
const found = shallowRef<Found>()
const problem = shallowRef<Failure>()
/** The provider whose form is open, `''` for a new one. */
const open = ref<string>()
const removing = ref<string>()
const busy = ref(false)

async function load() {
  if (!session.administrator) return
  const read = await outcome(api.GET('/api/v1/model-providers'))
  if (read.ok) found.value = read.data
  else problem.value = read
}

/** People choose from the new list at once, without a reload of the page. */
async function changed() {
  open.value = undefined
  removing.value = undefined
  problem.value = undefined
  await Promise.all([load(), chat.loadAgents()])
}

async function remove(name: string) {
  busy.value = true
  problem.value = undefined
  const done = await outcome(
    api.DELETE('/api/v1/model-providers/{name}', { params: { path: { name } } }),
  )
  if (done.ok || done.status === 404) await changed()
  else problem.value = done
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('providers.title')">
    <p v-if="!session.administrator">{{ t('providers.admin') }}</p>
    <template v-else>
      <section class="space-y-3">
        <p class="max-w-prose">{{ t('providers.intro') }}</p>
        <p v-if="found && !found.gateway" class="max-w-prose text-sm text-muted">
          {{ t('providers.noGateway') }}
        </p>
        <p v-if="found && !found.vault" role="status" class="max-w-prose">
          {{ t('errors.key_closed') }}
        </p>
        <ErrorNote
          v-if="problem"
          :text="problemText(problem)"
          :actions="[{ label: t('chat.readAgain'), onClick: changed }]"
        />
      </section>

      <template v-if="found">
        <PageSection :title="t('providers.list')">
          <p v-if="!found.providers.length">{{ t('providers.none') }}</p>
          <ul
            v-else
            :aria-label="t('providers.list')"
            class="divide-y divide-default border-y border-default"
          >
            <li v-for="provider in found.providers" :key="provider.name" class="space-y-3 py-2.5">
              <div class="flex flex-wrap items-center gap-2 text-sm">
                <div class="min-w-0 basis-full space-y-1 wrap-anywhere">
                  <h3 class="text-base font-semibold text-highlighted">{{ provider.name }}</h3>
                  <p class="text-muted">
                    {{ kindName(provider.kind) }} ·
                    {{ provider.role === null ? t('providers.byKey') : t('providers.byRole') }}
                  </p>
                  <p>{{ provider.models.map((model) => model.shown_as).join(', ') }}</p>
                </div>
                <ErrorNote
                  v-if="providerState(provider)"
                  quiet
                  :text="providerState(provider)"
                  class="basis-full"
                />
                <UButton
                  color="neutral"
                  variant="outline"
                  :aria-label="t('providers.changeNamed', { name: provider.name })"
                  :aria-expanded="open === provider.name"
                  @click="open = open === provider.name ? undefined : provider.name"
                >
                  {{ t('providers.change') }}
                </UButton>
                <UButton
                  v-if="removing !== provider.name"
                  color="neutral"
                  variant="outline"
                  :aria-label="t('providers.removeNamed', { name: provider.name })"
                  @click="removing = provider.name"
                >
                  {{ t('providers.remove') }}
                </UButton>
              </div>
              <div v-if="removing === provider.name" class="space-y-2 text-sm">
                <p class="max-w-prose">{{ t('providers.removeHint') }}</p>
                <div class="flex flex-wrap gap-2">
                  <UButton color="error" :loading="busy" @click="remove(provider.name)">
                    {{ t('providers.removeNow') }}
                  </UButton>
                  <UButton color="neutral" variant="outline" @click="removing = undefined">
                    {{ t('providers.cancel') }}
                  </UButton>
                </div>
              </div>
              <ProviderForm
                v-if="open === provider.name"
                :provider="provider"
                :gateway="found.gateway"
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
            {{ t('providers.add') }}
          </UButton>
        </PageSection>

        <PageSection v-if="open === ''" :title="t('providers.newOne')">
          <ProviderForm :gateway="found.gateway" @saved="changed" @cancel="open = undefined" />
        </PageSection>

        <PageSection :title="t('providers.configured')">
          <p class="max-w-prose text-sm text-muted">{{ t('providers.configuredHint') }}</p>
          <p class="wrap-anywhere">{{ found.configured.join(', ') }}</p>
        </PageSection>
      </template>
    </template>
  </ScrollPage>
</template>
