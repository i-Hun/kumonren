import type { ShallowRef } from 'vue'

/**
 * A scene that plays once while its element is in the middle of the screen and
 * then rests. `step` counts the moments of `times`, in seconds, that have passed.
 * With reduced motion the scene starts at its end.
 */
export function useStory(target: Readonly<ShallowRef<HTMLElement | null>>, times: number[]) {
  const step = ref(0)
  const still = ref(false)
  let elapsed = 0
  let last = 0
  let frame = 0
  let visible = false
  let observer: IntersectionObserver | undefined

  function tick(now: number) {
    // A tab in the background gives one long frame; the scene must not jump.
    elapsed += Math.min(0.05, (now - last) / 1000)
    last = now
    while (step.value < times.length && elapsed >= times[step.value]!) step.value++
    frame = step.value < times.length ? requestAnimationFrame(tick) : 0
  }

  function pause() {
    cancelAnimationFrame(frame)
    frame = 0
  }

  function play() {
    if (frame || !visible || step.value >= times.length) return
    last = performance.now()
    frame = requestAnimationFrame(tick)
  }

  function finish() {
    pause()
    step.value = times.length
  }

  function replay() {
    pause()
    elapsed = 0
    step.value = 0
    play()
  }

  onMounted(() => {
    still.value = matchMedia('(prefers-reduced-motion: reduce)').matches
    if (still.value) return finish()
    observer = new IntersectionObserver(
      (entries) => {
        visible = entries.at(-1)!.isIntersecting
        if (visible) play()
        else pause()
      },
      { rootMargin: '-28% 0px -28% 0px' },
    )
    observer.observe(target.value!)
  })
  onBeforeUnmount(() => {
    observer?.disconnect()
    pause()
  })

  return { step, still, finish, replay }
}
