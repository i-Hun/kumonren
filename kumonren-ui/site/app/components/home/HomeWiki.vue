<script setup lang="ts">
const sources = [
  {
    who: 'Ines',
    alias: '5c7a21d8',
    before: 'The new docs site ',
    fact: 'shipped',
    after: ' on Monday.',
  },
  {
    who: 'Omar',
    alias: 'b41f09ce',
    before: 'We run ',
    fact: 'version 2.4.0',
    after: ' there now.',
  },
  {
    who: 'Ines',
    alias: '5c7a21d8',
    before: 'The deadline for the old host is ',
    fact: '2027-01-12',
    after: '.',
  },
  {
    who: 'Lena',
    alias: '0d93e7a6',
    before: 'They told me the deadline is ',
    fact: '2027-01-19',
    after: '.',
  },
]
const page = [
  { name: 'Release status', facts: [{ source: 0, text: 'shipped' }] },
  { name: 'Version', facts: [{ source: 1, text: '2.4.0' }] },
  {
    name: 'Deadline',
    facts: [
      { source: 2, text: '2027-01-12' },
      { source: 3, text: '2027-01-19' },
    ],
  },
]
const notes = [
  'The page is empty.',
  'One fact, marked with its contributor.',
  'Two facts.',
  'Three facts.',
  'Two people name different dates. The page shows both.',
]

const { step, still, replay } = useStory(useTemplateRef('scene'), [0.8, 2.1, 3.4, 4.9])

/** A line from the words of each person to the fact on the page. */
const frame = useTemplateRef('frame')
const wires = ref<string[]>([])

function draw() {
  const box = frame.value!.getBoundingClientRect()
  const border = frame.value!.clientLeft
  const rect = (selector: string) => frame.value!.querySelector(selector)!.getBoundingClientRect()
  const right = rect('.page').left - box.left - border
  wires.value = sources.map((_, i) => {
    const words = rect(`[data-source="${i}"]`)
    const fact = rect(`[data-fact="${i}"]`)
    const left = words.right - box.left - border
    const middle = (left + right) / 2
    const from = words.top + words.height / 2 - box.top - border
    const to = fact.top + fact.height / 2 - box.top - border
    return `M${left} ${from}H${middle - 14}L${middle + 14} ${to}H${right}`
  })
}
let observer: ResizeObserver | undefined
onMounted(() => {
  // Also calls `draw` at once, and again when a font changes the layout.
  observer = new ResizeObserver(draw)
  observer.observe(frame.value!)
})
onBeforeUnmount(() => observer?.disconnect())
</script>

<template>
  <section id="wiki" ref="scene">
    <div class="wrap">
      <div class="head">
        <h2>The team wiki updates itself from the projects of its people</h2>
        <p>
          People link their projects to the team. A model picks out the release status, the version
          and the deadline. Each fact on the page is marked with its contributor, but not with a
          name. When two people disagree, the page shows both.
        </p>
      </div>
      <div ref="frame" class="frame wk">
        <svg class="wires" aria-hidden="true">
          <path
            v-for="(wire, i) in wires"
            :key="i"
            :d="wire"
            :class="{ on: i < step }"
            pathLength="1"
          />
        </svg>
        <div class="srcs">
          <h3>Linked projects</h3>
          <div
            v-for="({ who, before, fact, after }, i) in sources"
            :key="fact"
            class="src"
            :class="{ on: i < step }"
            :data-source="i"
          >
            <b>{{ who }}</b>
            <p>
              “{{ before }}<mark>{{ fact }}</mark
              >{{ after }}”
            </p>
          </div>
        </div>
        <div class="win page">
          <div class="wt">
            <b>Wiki of the docs team</b>
            <button v-if="!still" class="rp" type="button" @click="replay">Replay</button>
          </div>
          <div class="pg">
            <h3>Docs site</h3>
            <dl>
              <div v-for="{ name, facts } in page" :key="name">
                <dt>{{ name }}</dt>
                <dd
                  v-for="{ source: from, text } in facts"
                  :key="text"
                  :class="{ on: from < step }"
                  :data-fact="from"
                >
                  {{ text }}<small>Contributor {{ sources[from]!.alias }}</small>
                </dd>
              </div>
            </dl>
            <p class="wn" role="status">{{ notes[step] }}</p>
          </div>
        </div>
      </div>
      <p class="cap">
        Agents of the team read these pages when they work, with the rights of the person who asks.
        The wiki is off until an administrator turns it on.
      </p>
    </div>
  </section>
</template>
