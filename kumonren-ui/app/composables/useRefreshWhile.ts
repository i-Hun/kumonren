/**
 * Calls `load` again and again while `running` holds, one call at a time, so
 * long after the one before as `pause` says.
 */
export function useRefreshWhile(
  running: () => boolean,
  load: () => Promise<void>,
  pause: () => number = () => 3000,
) {
  let timer: ReturnType<typeof setTimeout> | undefined
  let gone = false
  function plan() {
    clearTimeout(timer)
    if (gone || !running()) return
    timer = setTimeout(async () => {
      await load()
      plan()
    }, pause())
  }
  watch([running, pause], plan, { immediate: true })
  onUnmounted(() => {
    gone = true
    clearTimeout(timer)
  })
}
