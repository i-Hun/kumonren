<script setup lang="ts">
import { t } from '~/utils/i18n'
import { newer, readVersion, updateCommand, type Version } from '~/utils/setup'

/** Tells the administrator of a release newer than this hub. */
const session = useSessionStore()
const api = useHub()
const available = computed(() => session.administrator && session.versionAvailable)
const version = useState<Version | null>('version', () => null)
async function load() {
  if (!available.value) {
    version.value = null
    return
  }
  const owner = session.person?.id
  const read = await readVersion(api)
  if (available.value && session.person?.id === owner && read.ok) version.value = read.data
}
useWhenSignedIn(load)
watch(available, load)
</script>

<template>
  <div
    v-if="available && version && newer(version.installed, version.latest)"
    role="status"
    class="rounded-md border border-default bg-default p-2.5 text-sm"
  >
    <p class="font-semibold text-highlighted">
      {{ t('setup.newRelease', { latest: version.latest }) }}
    </p>
    <p class="text-muted">
      {{ t('setup.updateWith') }} <code class="whitespace-nowrap">{{ updateCommand }}</code>
    </p>
  </div>
</template>
