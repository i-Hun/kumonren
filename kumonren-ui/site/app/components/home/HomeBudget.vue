<script setup lang="ts">
const limit = 5
const moments = [
  { at: 0, spent: 2.9, held: 0, note: 'A model call is about to start.' },
  { at: 1, spent: 2.9, held: 0.9, note: 'The hub holds the most this call can cost.' },
  { at: 2.6, spent: 3.4, held: 0, note: 'The call cost less. The rest is free again.' },
  { at: 4.2, spent: 3.4, held: 1.1, note: 'The next call is held.' },
  { at: 5.7, spent: 4.3, held: 0, note: 'Recorded.' },
  {
    at: 7.2,
    spent: 4.3,
    held: 0,
    note: 'The next call could cost $0.90, more than what is left. It is not sent.',
  },
]
const { step } = useStory(
  useTemplateRef('scene'),
  moments.slice(1).map(({ at }) => at),
)
const now = computed(() => moments[step.value]!)
const share = (dollars: number) => `${(dollars / limit) * 100}%`
</script>

<template>
  <div id="budget" ref="scene" class="half">
    <h2>Spending stops at the limit you set</h2>
    <p>
      Before each model call the hub holds the most it can cost. Then it records the real price.
      Limits work by person or team, by day or month.
    </p>
    <div class="money">
      <div class="meter tall">
        <i class="sp" :style="{ width: share(now.spent) }" />
        <i class="he" :style="{ left: share(now.spent), width: share(now.held) }" />
      </div>
      <dl>
        <div>
          <dt><i class="k1" />Spent</dt>
          <dd>${{ now.spent.toFixed(2) }}</dd>
        </div>
        <div>
          <dt><i class="k2" />Held</dt>
          <dd>${{ now.held.toFixed(2) }}</dd>
        </div>
        <div>
          <dt>Limit for today</dt>
          <dd>${{ limit.toFixed(2) }}</dd>
        </div>
      </dl>
      <p class="wn" role="status">{{ now.note }}</p>
    </div>
  </div>
</template>
