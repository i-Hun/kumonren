<script setup lang="ts">
/** The edge of a tiled roof under a black band: ribs, round end tiles, raised corners. */
const { chime = false } = defineProps<{ chime?: boolean }>()

const width = ref(0)
const roof = computed(() => {
  const small = width.value < 700
  const height = small ? 46 : 78
  const tiles = Math.ceil(width.value / (small ? 22 : 34) / 2) * 2
  const size = width.value / tiles
  const edge = (x: number) => height * (1 - 0.86 * Math.abs((x / width.value) * 2 - 1) ** 3.2)
  const ends = Array.from({ length: tiles + 1 }, (_, i) => ({ x: i * size, y: edge(i * size) }))
  const waves = ends
    .slice(0, -1)
    .reverse()
    .map(({ x, y }) => `Q${x + size / 2} ${edge(x + size / 2) + size * 0.62} ${x} ${y}`)
  const bell = ends[Math.round(tiles * (small ? 0.86 : 0.9))]
  return {
    size,
    ends,
    shape: `M0 -2H${width.value}V${edge(width.value)}${waves.join('')}Z`,
    ribs: ends
      .flatMap(({ x, y }) =>
        [-0.3, 0.3].map((side) => `M${x + size * side} ${y - size * 0.1}V${y - height * 0.95}`),
      )
      .join(''),
    bell: bell && { x: bell.x, y: bell.y + size * 0.3 },
  }
})

const measure = () => (width.value = document.documentElement.clientWidth)
onMounted(() => {
  measure()
  addEventListener('resize', measure)
})
onBeforeUnmount(() => removeEventListener('resize', measure))
</script>

<template>
  <div class="eave" aria-hidden="true">
    <svg v-if="width">
      <path :d="roof.shape" class="ink-fill" />
      <path :d="roof.ribs" class="rib" />
      <g v-for="{ x, y } in roof.ends" :key="x">
        <circle
          :cx="x"
          :cy="y"
          :r="roof.size * 0.3"
          class="tile"
          :stroke-width="roof.size * 0.13"
        />
        <circle :cx="x" :cy="y" :r="roof.size * 0.09" class="ink-fill" />
      </g>
      <g v-if="chime && roof.bell" :transform="`translate(${roof.bell.x} ${roof.bell.y})`">
        <g class="chime">
          <path d="M0 0v20M0 42v16" class="cord" />
          <path d="M-9 42q0-22 9-22q9 0 9 22z" class="ink-fill" />
          <path d="M-17 66q12-13 26-1l9-7v16l-9-7q-14 11-26-1z" class="ink-fill" />
        </g>
      </g>
    </svg>
  </div>
</template>
