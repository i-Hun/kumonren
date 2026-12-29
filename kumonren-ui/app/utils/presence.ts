/** What only a person does. A pointer that rests may move when the page changes under it. */
const signs = ['pointerdown', 'wheel', 'keydown'] as const

/** Tells whether nobody has touched the page for `longest` milliseconds, until `stop`. */
export function watchPresence(longest: number) {
  let touched = performance.now()
  const touch = () => (touched = performance.now())
  const options = { capture: true, passive: true }
  for (const sign of signs) document.addEventListener(sign, touch, options)

  const away = () => performance.now() - touched >= longest

  function stop() {
    for (const sign of signs) document.removeEventListener(sign, touch, options)
  }

  return { away, stop }
}

export type Presence = ReturnType<typeof watchPresence>
