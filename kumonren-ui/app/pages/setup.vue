<script setup lang="ts">
import { t } from '~/utils/i18n'

const session = useSessionStore()
const teamStatus = computed(() => session.administrator && session.teamSetupAvailable)
const chat = useChatStore()
const { setup, formSetup, problem, load, available, captureAccess, waitForLiveSetup } = useSetup()
const pending = shallowRef<AbortSignal>()
const applying = computed(() => pending.value !== undefined && pending.value === captureAccess())
const busy = computed(() => applying.value || !available.value)
const applied = ref(false)
const lost = ref(false)
/** A new one after each save, so the fields show what the hub now runs. */
const version = ref(0)

async function apply(revision: number, access: AbortSignal) {
  if (access.aborted) return
  pending.value = access
  applied.value = lost.value = false
  const found = await waitForLiveSetup(revision, access)
  if (pending.value === access) pending.value = undefined
  if (access.aborted) return
  if (!found) return void (lost.value = true)
  version.value++
  applied.value = true
  void chat.loadAgents()
}
</script>

<template>
  <ScrollPage :title="t(teamStatus ? 'setup.teamTitle' : 'setup.title')">
    <TeamSetupStatus v-if="teamStatus" :key="session.person?.id" />
    <template v-else>
      <section class="space-y-3">
        <p class="max-w-prose">{{ t('setup.intro') }}</p>
        <p v-if="applying" role="status" class="text-muted">{{ t('setup.applying') }}</p>
        <p v-if="applied" role="status">{{ t('setup.applied') }}</p>
        <ErrorNote
          v-if="lost"
          :text="t('setup.lost')"
          :actions="[{ label: t('chat.readAgain'), onClick: load }]"
        />
        <ErrorNote
          v-if="problem"
          :text="problemText(problem)"
          :actions="[{ label: t('chat.readAgain'), onClick: load }]"
        />
        <p v-else-if="!setup" class="text-muted">{{ t('setup.notHere') }}</p>
        <ErrorNote
          v-if="setup?.unreadable?.length"
          :text="t('setup.unreadable', { names: setup.unreadable.join(', ') })"
        />
        <p v-if="setup?.unknown_settings?.length" role="status" class="text-sm">
          {{ t('setup.unknownSettings', { names: setup.unknown_settings.join(', ') }) }}
        </p>
      </section>
      <template v-if="formSetup">
        <PageSection v-show="available" :title="t('setup.modelSection')">
          <SetupModel
            :key="version"
            :setup="formSetup"
            :busy="busy"
            :capture-access="captureAccess"
            @saved="apply"
          />
        </PageSection>
        <PageSection v-show="available" :title="t('setup.chatSection')">
          <SetupChat
            :key="version"
            :setup="formSetup"
            :busy="busy"
            :capture-access="captureAccess"
            @saved="apply"
          />
        </PageSection>
        <PageSection v-show="available" :title="t('setup.transcriptionSection')">
          <SetupMedia
            :key="version"
            :setup="formSetup"
            service="transcription"
            :busy="busy"
            :capture-access="captureAccess"
            @saved="apply"
          />
        </PageSection>
        <PageSection v-show="available" :title="t('setup.speechSection')">
          <SetupMedia
            :key="version"
            :setup="formSetup"
            service="speech"
            :busy="busy"
            :capture-access="captureAccess"
            @saved="apply"
          />
        </PageSection>
      </template>
    </template>
  </ScrollPage>
</template>
