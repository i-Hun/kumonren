import type { paths } from '~/types/api'
import { useSessionStore } from '~/stores/session'

type Spend = paths['/api/v1/spend']['get']['responses'][200]['content']['application/json']

/**
 * What the person spent, what else they may see and which limits are near. The
 * menu, the start page and the page Spend share one reading.
 */
export function useSpend() {
  const api = useHub()
  const session = useSessionStore()
  const read = useState<{ of?: string; spend: Spend } | null>('spend', () => null)
  const reading = useState('spend-reading', () => 0)
  async function load() {
    const now = ++reading.value
    const of = session.person?.id
    const answer = await outcome(api.GET('/api/v1/spend'))
    if (now === reading.value && of === session.person?.id) {
      read.value = answer.ok && answer.data.warnings ? { of, spend: answer.data } : null
    }
    return answer
  }
  // What was read for one person is not shown to the next one.
  const spend = computed(() =>
    read.value?.of === session.person?.id ? read.value?.spend : undefined,
  )
  return { spend, load }
}
