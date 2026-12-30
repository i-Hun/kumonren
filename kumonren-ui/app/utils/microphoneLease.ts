import { computed, shallowRef } from 'vue'

// A browser request can outlive its composer and hold only a weak reference to its recognizer.
const owner = shallowRef<{ resource?: object } | null>(null)
export const microphoneBusy = computed(() => owner.value !== null)

/** Keep ownership until the browser capture has ended or its late stream is discarded. */
export function claimMicrophone(resource?: object): (() => void) | undefined {
  if (owner.value !== null) return
  const token = { resource }
  owner.value = token
  return () => {
    if (owner.value === token) owner.value = null
  }
}
