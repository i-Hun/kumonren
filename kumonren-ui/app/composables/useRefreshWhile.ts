/** Calls `load` again and again while `running` holds, one call at a time. */
export function useRefreshWhile(running: () => boolean, load: () => Promise<void>) {
  let timer: ReturnType<typeof setTimeout> | undefined
  let gone = false
  function plan() {
    clearTimeout(timer)
    if (gone || !running()) return
    timer = setTimeout(async () => {
      await load()
      plan()
    }, 3000)
  }
  watch(running, plan)
  onUnmounted(() => {
    gone = true
    clearTimeout(timer)
  })
}
