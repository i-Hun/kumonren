import type { Agents } from '~/types/chat'
import { outcome } from '~/utils/outcome'

/**
 * The teams that this person may ask and the model of the hub, read when a page
 * opens. `null` until the hub has answered.
 */
export function useAgents() {
  const agents = shallowRef<Agents | null>(null)
  onMounted(async () => {
    const read = await outcome(useHub().GET('/api/v1/agents'))
    if (read.ok) agents.value = read.data
  })
  return agents
}
