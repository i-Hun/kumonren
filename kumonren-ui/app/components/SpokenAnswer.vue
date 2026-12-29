<script setup lang="ts">
import { useSessionStore } from '~/stores/session'
import { spokenText } from '~/utils/answer'
import { t } from '~/utils/i18n'
import { outcome, problemText, type Failure } from '~/utils/outcome'

const { answer, notes = '' } = defineProps<{ answer: string; notes?: string }>()

const session = useSessionStore()
const hub = useHub()
const text = computed(() => spokenText(answer, notes))
const sound = ref<string | null>(null)
const reading = ref(false)
let disposed = false
const problem = shallowRef<Failure | null>(null)

/** Each press that gets here is paid, so the sound is asked for once. */
async function listen() {
  reading.value = true
  problem.value = null
  const made = await outcome(
    hub.POST('/api/v1/speech', { body: { text: text.value }, parseAs: 'blob' }),
  )
  if (disposed) return
  reading.value = false
  if (made.ok) sound.value = URL.createObjectURL(made.data as unknown as Blob)
  else problem.value = made
}

onBeforeUnmount(() => {
  disposed = true
  if (sound.value) URL.revokeObjectURL(sound.value)
})
</script>

<template>
  <div v-if="session.speech && text.trim()" class="grid justify-items-start gap-2">
    <audio v-if="sound" :src="sound" controls autoplay :aria-label="t('chat.readAloud')" />
    <UButton
      v-else
      color="neutral"
      variant="ghost"
      size="sm"
      icon="i-lucide-volume-2"
      :loading="reading"
      :disabled="reading"
      @click="listen"
    >
      {{ t('chat.listen') }}
    </UButton>
    <ErrorNote v-if="problem" :text="problemText(problem)" />
  </div>
</template>
