/** Comments change even while the agent is idle. Reopen a hidden tab with a
 * fresh reading, but leave the sign-in and a missing board or task alone. */
export function useBoardRefresh(loaded: () => boolean, read: () => Promise<void>) {
  const session = useSessionStore()
  const visible = ref(document.visibilityState === 'visible')
  const active = () => visible.value && session.status === 'in' && loaded()
  function visibilityChanged() {
    visible.value = document.visibilityState === 'visible'
    if (active()) void read()
  }
  onMounted(() => document.addEventListener('visibilitychange', visibilityChanged))
  onBeforeUnmount(() => document.removeEventListener('visibilitychange', visibilityChanged))
  useRefreshWhile(active, read)
}
