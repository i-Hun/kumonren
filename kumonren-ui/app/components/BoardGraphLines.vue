<script setup lang="ts">
const props = defineProps<{
  viewport: HTMLElement | null
  children: Map<string, string[]>
  upstream: Set<string>
  downstream: Set<string>
  selected: string
  preview?: { id: string; x: number; y: number }
}>()

const canvas = useTemplateRef('canvas')
interface Box {
  id: string
  x: number
  y: number
  right: number
  top: number
  step: number
  incoming: Edge[]
  outgoing: Edge[]
}
interface Edge {
  from: Box
  to: Box
  start: number
  end: number
}
const boxes = new Map<string, Box>()

function port(box: Box, index: number, count: number) {
  return box.top + (2 * (box.y - box.top) * (index + 1)) / (count + 1)
}

// Only the viewport needs pixels, even for hundreds of steps. Keep positions in
// scroll coordinates so moving a pointer or scrolling needs no card measurements.
function measure() {
  const layer = canvas.value
  if (!layer || !props.viewport || !layer.clientWidth) return
  const ratio = window.devicePixelRatio
  const width = Math.round(layer.clientWidth * ratio)
  const height = Math.round(layer.clientHeight * ratio)
  if (layer.width !== width) layer.width = width
  if (layer.height !== height) layer.height = height
  boxes.clear()
  for (const node of props.viewport.querySelectorAll<HTMLElement>('[data-card]')) {
    boxes.set(node.dataset.card!, {
      id: node.dataset.card!,
      incoming: [],
      outgoing: [],
      x: node.offsetLeft,
      right: node.offsetLeft + node.offsetWidth,
      y: node.offsetTop + node.offsetHeight / 2,
      top: node.offsetTop,
      step: Number(node.dataset.step),
    })
  }
  // Visit sources in column order so longer incoming links get the upper ports.
  for (const from of boxes.values()) {
    for (const id of props.children.get(from.id) ?? []) {
      const to = boxes.get(id)!
      const edge = { from, to, start: 0, end: 0 }
      from.outgoing.push(edge)
      to.incoming.push(edge)
    }
    from.outgoing.sort((a, b) => b.to.step - a.to.step || a.to.y - b.to.y)
    from.outgoing.forEach((edge, i) => (edge.start = port(from, i, from.outgoing.length)))
    from.incoming.forEach((edge, i) => (edge.end = port(from, i, from.incoming.length)))
  }
  draw()
}

function arrow(ctx: CanvasRenderingContext2D, x: number, y: number, angle = 0) {
  ctx.stroke()
  ctx.save()
  ctx.translate(x, y)
  ctx.rotate(angle)
  ctx.beginPath()
  ctx.moveTo(0, 0)
  ctx.lineTo(-9, -5)
  ctx.lineTo(-9, 5)
  ctx.fillStyle = ctx.strokeStyle
  ctx.fill()
  ctx.restore()
}

function connect(ctx: CanvasRenderingContext2D, { from, to, start, end }: Edge) {
  ctx.beginPath()
  ctx.moveTo(from.right, start)
  if (to.step === from.step + 1) {
    const middle = (from.right + to.x) / 2
    ctx.bezierCurveTo(middle, start, middle, end, to.x - 8, end)
  } else {
    // Cross intervening columns in the empty lane above the source row.
    const lane = from.top - 16
    const left = from.right + 20
    const right = to.x - 20
    ctx.arcTo(left, start, left, lane, 8)
    ctx.arcTo(left, lane, right, lane, 8)
    ctx.arcTo(right, lane, right, end, 8)
    ctx.arcTo(right, end, to.x, end, 8)
    ctx.lineTo(to.x - 8, end)
  }
  arrow(ctx, to.x, end)
}

function draw() {
  const layer = canvas.value
  const view = props.viewport
  if (!layer?.clientWidth || !view) return
  const ctx = layer.getContext('2d')!
  const ratio = window.devicePixelRatio
  ctx.setTransform(ratio, 0, 0, ratio, 0, 0)
  ctx.clearRect(0, 0, layer.clientWidth, layer.clientHeight)
  ctx.translate(-view.scrollLeft, -view.scrollTop)
  ctx.lineJoin = 'round'
  const style = getComputedStyle(layer)
  const lead = style.getPropertyValue('--lead-ink')
  const left = view.scrollLeft
  const right = left + view.clientWidth
  for (const [id, from] of boxes) {
    if (from.right > right) continue
    for (const edge of from.outgoing) {
      if (edge.to.x < left) continue
      const target = edge.to.id
      const traced =
        (props.upstream.has(id) && (target === props.selected || props.upstream.has(target))) ||
        (props.downstream.has(target) && (id === props.selected || props.downstream.has(id)))
      ctx.strokeStyle = traced ? lead : style.color
      ctx.lineWidth = traced ? 3 : 1.5
      connect(ctx, edge)
    }
  }
  if (props.preview) {
    const from = boxes.get(props.preview.id)
    if (!from) return
    const rect = layer.getBoundingClientRect()
    const x = props.preview.x - rect.left + view.scrollLeft
    const y = props.preview.y - rect.top + view.scrollTop
    ctx.strokeStyle = lead
    ctx.lineWidth = 2
    ctx.beginPath()
    ctx.moveTo(from.right, from.y)
    ctx.lineTo(x, y)
    arrow(ctx, x, y, Math.atan2(y - from.y, x - from.right))
  }
}

onMounted(() => {
  const size = new ResizeObserver(measure)
  size.observe(canvas.value!)
  const theme = new MutationObserver(draw)
  theme.observe(document.documentElement, { attributes: true, attributeFilter: ['style', 'class'] })
  onBeforeUnmount(() => {
    size.disconnect()
    theme.disconnect()
  })
})
watch(
  () => props.viewport,
  (view, _, cleanup) => {
    view?.addEventListener('scroll', draw)
    cleanup(() => view?.removeEventListener('scroll', draw))
    measure()
  },
  { flush: 'post' },
)
watch(() => props.children, measure, { flush: 'post' })
watch(() => [props.selected, props.preview], draw, { flush: 'post' })
</script>

<template>
  <canvas
    ref="canvas"
    aria-hidden="true"
    class="pointer-events-none absolute inset-0 z-10 size-full text-muted max-md:hidden"
  />
</template>
