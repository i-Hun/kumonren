<script setup lang="ts">
const parts = [
  { title: 'Guides', log: ['open 96 pages', '2 dead links', 'fix guide.md'] },
  { title: 'API pages', log: ['open 140 pages', 'all links work'] },
  { title: 'Blog', log: ['open 54 posts', '7 dead links', 'fix 7 posts'] },
  { title: 'Images', log: ['open 28 files', '1 is missing', 'ask for a copy'] },
]
const limit = 3

/** When each agent starts, writes its lines and ends, in seconds. */
const schedule = parts.map(({ log }, i) => {
  const start = 1.3 + i * 0.22
  const pace = 1 + i * 0.17
  return {
    start,
    lines: log.map((_, line) => start + 1 + line * pace),
    end: start + 1.1 + log.length * pace,
    cost: 0.11 + 0.03 * i,
  }
})
const split = 0.7
const wait = 2.4
const last = Math.max(...schedule.map(({ end }) => end)) + 0.9
const times = [
  split,
  wait,
  last,
  ...schedule.flatMap(({ start, lines, end }) => [start, ...lines, end]),
].sort((a, b) => a - b)

const { step, still, replay } = useStory(useTemplateRef('scene'), times)
const now = computed(() => (step.value ? times[step.value - 1]! : 0))
const agents = computed(() =>
  schedule.map(({ start, lines, end, cost }) => {
    const written = lines.filter((at) => at <= now.value).length
    return { on: start <= now.value, done: end <= now.value, written, spent: written * cost }
  }),
)
const spent = computed(
  () => agents.value.reduce((sum, agent) => sum + agent.spent, 0) + (now.value >= last ? 0.12 : 0),
)
const lead = computed(() => {
  if (now.value >= last) return 'has the answer: 318 pages checked, 9 links fixed, 1 image missing'
  if (now.value >= wait) return 'waits for the results'
  if (now.value >= split) return 'splits “Check every link” into 4 parts'
  return 'has a new job: check every link'
})
</script>

<template>
  <section id="parallel" ref="scene" class="black">
    <div class="wrap">
      <div class="head">
        <h2>Several agents work on one job at the same time</h2>
        <p>
          A lead agent splits the job. Each part goes to its own agent with its own conversation and
          sandbox. All of them spend from the budget of the lead, and when you stop the lead, they
          stop too.
        </p>
      </div>
      <div class="lead">
        <div>
          <b>Lead agent</b><span>{{ lead }}</span>
        </div>
        <button v-if="!still" class="rp" type="button" @click="replay">Replay</button>
      </div>
      <div class="strip">
        <div
          v-for="({ title, log }, i) in parts"
          :key="title"
          class="part"
          :class="{ on: agents[i]!.on, run: agents[i]!.on && !agents[i]!.done }"
        >
          <span class="sl" />
          <div>
            <h3>{{ title }}</h3>
            <small>Agent {{ i + 1 }}, own sandbox</small>
            <ul>
              <li v-for="(line, j) in log" :key="line" :class="{ on: j < agents[i]!.written }">
                {{ line }}
              </li>
            </ul>
            <StatusLabel :state="agents[i]!.done ? 'done' : 'run'">
              {{ agents[i]!.done ? 'Finished' : 'Working' }}
            </StatusLabel>
          </div>
        </div>
      </div>
      <div class="pool">
        <span>One budget</span>
        <div class="meter"><i :style="{ width: `${(spent / limit) * 100}%` }" /></div>
        <b>${{ spent.toFixed(2) }} of ${{ limit.toFixed(2) }}</b>
      </div>
    </div>
    <RoofEdge chime />
  </section>
</template>
