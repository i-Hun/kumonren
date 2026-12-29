<script setup lang="ts">
const work = [
  'Read the list',
  'Open part one',
  'Save the findings',
  'Open part two',
  'Write the answer',
]
/** Engine 1 finishes three steps and stops; engine 2 goes on from the fourth. */
const moments = [
  { at: 0, done: 0, first: 'works on it', second: 'ready' },
  { at: 0.9, done: 1, first: 'works on it', second: 'ready' },
  { at: 1.8, done: 2, first: 'works on it', second: 'ready' },
  { at: 2.7, done: 3, first: 'works on it', second: 'ready' },
  { at: 3.4, done: 3, first: 'stopped', second: 'ready' },
  { at: 4.8, done: 3, first: 'stopped', second: 'continues at step 4' },
  { at: 5.9, done: 4, first: 'stopped', second: 'continues at step 4' },
  { at: 7, done: 5, first: 'stopped', second: 'finished the work' },
]
const { step, still, replay } = useStory(
  useTemplateRef('scene'),
  moments.slice(1).map(({ at }) => at),
)
const now = computed(() => moments[step.value]!)
</script>

<template>
  <section id="engine" ref="scene" class="black">
    <div class="wrap">
      <div class="head">
        <h2>If a server fails, another one continues the work</h2>
        <p>
          Kumonren runs on the Erlang virtual machine, which was made for phone networks. Each step
          is saved in PostgreSQL, so another engine goes on from the last one. A call that may
          already have been sent is not sent again by itself.
        </p>
      </div>
      <div class="en">
        <div class="srv" :class="now.first === 'stopped' ? 'dead' : 'on'">
          <b>Engine 1</b><span>{{ now.first }}</span>
        </div>
        <ol class="steps">
          <li
            v-for="(name, i) in work"
            :key="name"
            :class="{ ok: i < now.done, now: i === now.done }"
          >
            {{ name }}<small v-if="i < now.done">Engine {{ i < 3 ? 1 : 2 }}</small>
          </li>
        </ol>
        <div class="srv" :class="{ on: now.second !== 'ready' }">
          <b>Engine 2</b><span>{{ now.second }}</span>
        </div>
      </div>
      <button v-if="!still" class="rp" type="button" @click="replay">Replay</button>
    </div>
    <RoofEdge />
  </section>
</template>
