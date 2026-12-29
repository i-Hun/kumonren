<script setup lang="ts">
type Column = 'todo' | 'run' | 'rev' | 'done'

const columns: [Column, string][] = [
  ['todo', 'To do'],
  ['run', 'Running'],
  ['rev', 'Review'],
  ['done', 'Done'],
]
const start = (): { title: string; who: string; column: Column }[] => [
  { title: 'Fix the search page', who: 'coder agent', column: 'todo' },
  { title: 'Translate the guide', who: 'docs agent', column: 'todo' },
  { title: 'Renew the domain', who: 'Omar', column: 'run' },
  { title: 'Check every link', who: 'docs agent', column: 'run' },
  { title: 'List the old pages', who: 'docs agent', column: 'done' },
]
const moves: [at: number, card: number, to: Column][] = [
  [1, 3, 'rev'],
  [2.1, 0, 'run'],
  [3.6, 2, 'done'],
  [4.7, 1, 'run'],
  [6.4, 0, 'rev'],
]

const scene = useTemplateRef('scene')
const cards = ref(start())
const { step, still, replay } = useStory(
  scene,
  moves.map(([at]) => at),
)

const element = (title: string) =>
  scene.value?.querySelector<HTMLElement>(`[data-card="${title}"]`) ?? undefined

/** Moves a card to the end of a column; it slides there from its old place. */
async function move(title: string, to: Column) {
  const index = cards.value.findIndex((card) => card.title === title)
  if (cards.value[index]!.column === to) return
  const from = element(title)?.getBoundingClientRect()
  const [card] = cards.value.splice(index, 1)
  cards.value.push({ ...card!, column: to })
  await nextTick()
  const target = element(title)
  if (still.value || !from || !target) return
  const { left, top } = target.getBoundingClientRect()
  target.animate(
    [
      { transform: `translate(${from.left - left}px, ${from.top - top}px)`, zIndex: 2 },
      { transform: 'none', zIndex: 2 },
    ],
    { duration: 750, easing: 'cubic-bezier(.3, .9, .2, 1)' },
  )
}

watch(step, (now, before) => {
  if (now < before) cards.value = start()
  for (const [, card, to] of moves.slice(now < before ? 0 : before, now))
    // A person may have accepted this card before the scene got to it.
    void move(start()[card]!.title, to)
})

const plan = [
  'Collect the changes',
  'Write the release notes',
  'Check the examples',
  'Draft the announcement',
]
/** Steps of the plan that are ready; none before a person starts it. */
const ready = ref<number>()
const accepted = ref(false)
const planNote = computed(() => {
  if (accepted.value) return 'Accepted.'
  if (ready.value === undefined) return '4 steps. Waits for you.'
  if (ready.value === plan.length) return 'Ready. You accept one result.'
  return `Step ${ready.value + 1} of ${plan.length}`
})
let timer: ReturnType<typeof setInterval> | undefined

function press() {
  if (ready.value === plan.length) {
    accepted.value = true
    return
  }
  ready.value = still.value ? plan.length : 0
  if (still.value) return
  timer = setInterval(() => {
    ready.value!++
    if (ready.value === plan.length) clearInterval(timer)
  }, 1100)
}
onBeforeUnmount(() => clearInterval(timer))
</script>

<template>
  <section id="boards" ref="scene">
    <div class="wrap">
      <div class="head">
        <h2>A board for every team and a private one for every person</h2>
        <p>
          Give a card to a colleague or to an agent. The agent does the work, reports on the card
          and says what holds it up. A person can accept the result before it counts as done.
        </p>
      </div>
      <div class="spread two">
        <div class="win">
          <div class="wt">
            <b>Board of the docs team</b>
            <button v-if="!still" class="rp" type="button" @click="replay">Replay</button>
          </div>
          <div class="kb">
            <div v-for="[column, name] in columns" :key="column" class="col">
              <h3>{{ name }}</h3>
              <div
                v-for="card in cards.filter((c) => c.column === column)"
                :key="card.title"
                class="card"
                :data-card="card.title"
                :data-s="column"
              >
                {{ card.title }}<small>{{ card.who }}</small>
                <button
                  v-if="column === 'rev'"
                  type="button"
                  class="b1"
                  @click="move(card.title, 'done')"
                >
                  Accept
                </button>
              </div>
            </div>
          </div>
        </div>
        <div class="small">
          <div class="win">
            <div class="wt"><b>My board</b><span class="mut">Only you see it</span></div>
            <div class="plan">
              <h3>Prepare the spring release</h3>
              <p role="status">{{ planNote }}</p>
              <ol>
                <li
                  v-for="(part, i) in plan"
                  :key="part"
                  :class="{ on: i === ready, ok: ready !== undefined && i < ready }"
                >
                  {{ part }}
                </li>
              </ol>
              <div class="bt">
                <button
                  type="button"
                  class="b1"
                  :disabled="accepted || (ready !== undefined && ready < plan.length)"
                  @click="press"
                >
                  <template v-if="accepted">Done</template>
                  <template v-else-if="ready === undefined">Start plan</template>
                  <template v-else-if="ready < plan.length">Started</template>
                  <template v-else>Accept the result</template>
                </button>
              </div>
            </div>
          </div>
          <p class="cap">
            A large request becomes a plan on your own board. Nothing starts until you press the
            button. Try it.
          </p>
        </div>
      </div>
    </div>
  </section>
</template>
