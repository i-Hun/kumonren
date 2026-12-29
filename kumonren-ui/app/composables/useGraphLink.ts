function sameLayout(before: BoardCard[][], after: BoardCard[][]) {
  return (
    before.length === after.length &&
    before.every((column, step) => {
      const next = after[step]!
      return column.length === next.length && column.every((card, row) => card.id === next[row]!.id)
    })
  )
}

/** Only movement chooses a drag target. Release can confirm that ID, never substitute another. */
export function useGraphLink(
  viewport: Readonly<Ref<HTMLElement | null>>,
  columns: () => BoardCard[][],
  link: (from: string, to: string) => void,
) {
  const source = ref('')
  const preview = shallowRef<{ id: string; x: number; y: number; target: string | undefined }>()
  let start:
    { handle: HTMLElement; pointerId: number; id: string; x: number; y: number } | undefined
  let dragged = false

  function targetAt({ clientX, clientY }: PointerEvent) {
    const card = document.elementFromPoint(clientX, clientY)?.closest<HTMLElement>('[data-card]')
    if (card && viewport.value?.contains(card)) return card.dataset.card
  }

  function begin(event: PointerEvent, id: string) {
    if (!event.isPrimary || event.button !== 0) return
    preview.value = undefined
    dragged = false
    const handle = event.currentTarget as HTMLElement
    handle.setPointerCapture(event.pointerId)
    start = { handle, pointerId: event.pointerId, id, x: event.clientX, y: event.clientY }
  }

  function draw(event: PointerEvent) {
    if (event.pointerId !== start?.pointerId) return
    const { clientX: x, clientY: y } = event
    const last = preview.value
    if (last && last.x === x && last.y === y) return
    if (!last && Math.hypot(x - start.x, y - start.y) < 5) return
    dragged = true
    preview.value = { id: start.id, x, y, target: targetAt(event) }
  }

  function cancel() {
    source.value = ''
    preview.value = undefined
    start = undefined
  }

  function lostCapture(event: PointerEvent) {
    if (event.pointerId === start?.pointerId) cancel()
  }

  function drop(event: PointerEvent) {
    if (event.pointerId !== start?.pointerId) return
    start = undefined
    const drag = preview.value
    if (!drag) return
    cancel()
    if (drag.target && targetAt(event) === drag.target) link(drag.id, drag.target)
  }

  function choose(event: MouseEvent, id: string) {
    if (dragged && event.detail) return
    if (!source.value) source.value = id
    else if (source.value === id) cancel()
    else link(source.value, id)
  }

  watch(
    columns,
    (current, previous) => {
      if (start && (!start.handle.isConnected || !sameLayout(previous, current))) cancel()
    },
    { flush: 'post' },
  )

  return { source, preview, begin, draw, drop, lostCapture, choose, cancel }
}
