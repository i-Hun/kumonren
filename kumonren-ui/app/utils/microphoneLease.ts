import { computed, shallowRef } from 'vue'

// A browser permission request or recorder can outlive its composer.
const owner = shallowRef<symbol | null>(null)
export const microphoneBusy = computed(() => owner.value !== null)

/** Keep ownership until the browser capture has ended or its late stream is discarded. */
export function claimMicrophone(): (() => void) | undefined {
  if (owner.value !== null) return
  const token = Symbol()
  owner.value = token
  return () => {
    if (owner.value === token) owner.value = null
  }
}
