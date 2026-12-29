<script setup lang="ts">
/** What a call does, from the least to the most: read, can be undone, cannot be undone. */
type Reach = 0 | 1 | 2

const company = ref<Reach>(2)
const person = ref<'limited' | 'full' | 'yolo'>('full')
const actions: { name: string; reach: Reach; critical?: true }[] = [
  { name: 'Read the host records', reach: 0 },
  { name: 'Edit the redirect file', reach: 1 },
  { name: 'Delete the old host', reach: 2, critical: true },
  { name: 'Email the customers', reach: 2 },
]
const levels = ['Reading only', 'Changes that can be undone', 'Everything']

// The rule of the hub: the level of the company first, then the choice of the person.
const asks = computed(() =>
  actions.map(
    ({ reach, critical }) =>
      reach > company.value ||
      (person.value === 'limited' && reach === 2) ||
      (person.value === 'full' && critical === true),
  ),
)
const note = computed(() => {
  if (company.value < 2 && person.value !== 'limited')
    return 'This person chose more, but the company limit is lower, so the agent still asks.'
  const questions = asks.value.filter(Boolean).length
  if (questions === 0)
    return 'The agent finishes alone. Budgets, rights and the Stop button still apply.'
  if (questions === 3) return 'The agent asks before every change.'
  if (person.value === 'full') return 'The agent works alone until something critical.'
  return 'The agent asks before irreversible changes and outgoing messages.'
})
</script>

<template>
  <section id="autonomy">
    <div class="wrap">
      <div class="head">
        <h2>You decide what agents may do without asking</h2>
        <p>
          The company sets the upper limit. Inside it, each person chooses how much their own agent
          decides alone. An agent cannot change either setting. Try them.
        </p>
      </div>
      <div class="frame au">
        <div class="set">
          <fieldset>
            <legend>The company allows without a question</legend>
            <label v-for="(level, i) in levels" :key="level">
              <input v-model="company" type="radio" name="company" :value="i" />
              <span>{{ level }}</span>
            </label>
          </fieldset>
          <fieldset>
            <legend>This person chose</legend>
            <label>
              <input v-model="person" type="radio" name="person" value="limited" />
              <span>Limited: ask me before irreversible changes and outgoing messages</span>
            </label>
            <label :class="{ limited: company < 2 }">
              <input v-model="person" type="radio" name="person" value="full" />
              <span>Full, the default: ask me only before critical actions</span>
            </label>
            <label :class="{ limited: company < 2 }">
              <input v-model="person" type="radio" name="person" value="yolo" />
              <span>Yolo: ask me nothing</span>
            </label>
          </fieldset>
        </div>
        <div class="win acts">
          <div class="wt"><b>What the agent does now</b></div>
          <ul>
            <li v-for="({ name }, i) in actions" :key="name" :class="{ q: asks[i] }">
              <b>{{ name }}</b>
              <span v-if="asks[i]"><i class="hand" />Asks you first</span>
              <span v-else>Goes ahead</span>
            </li>
          </ul>
          <p class="wn" role="status">{{ note }}</p>
        </div>
      </div>
      <p class="cap">
        Single tools can have rules of their own, with named people who approve them. In the current
        source, each person makes this choice on the Autonomy page of the web UI.
      </p>
    </div>
  </section>
</template>
