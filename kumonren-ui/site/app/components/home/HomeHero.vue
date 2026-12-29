<script setup lang="ts">
const { step, finish } = useStory(useTemplateRef('scene'), [1.1, 2.2, 3.4, 4.5])
const answer = ref<string>()
const asks = computed(() => step.value === 4 && !answer.value)
const note = computed(
  () =>
    answer.value ??
    (asks.value
      ? 'It shows exactly what will be sent.'
      : 'The agent works on its own until it needs you.'),
)

function decide(result: string) {
  finish()
  answer.value = result
}
</script>

<template>
  <section id="top" ref="scene" class="hero">
    <div class="ink"><BrandMark large /></div>
    <div class="wrap">
      <div class="copy">
        <h1>Run AI agents for your whole company</h1>
        <p>
          Kumonren is an open-source enterprise agent harness, written in Gleam. Every person gets
          an agent, every team gets a shared one, and the company controls rights, actions and
          spending. It runs on your own servers.
        </p>
        <div class="cta">
          <a class="btn" href="#run">Install Kumonren</a>
          <a class="lnk" href="#boards">See what it does</a>
        </div>
      </div>
      <div class="win hw">
        <div class="wt">
          <b>Move the docs site</b>
          <StatusLabel v-if="answer" state="done">Done</StatusLabel>
          <StatusLabel v-else-if="asks" state="ask">Waiting for you</StatusLabel>
          <StatusLabel v-else state="run">Working</StatusLabel>
        </div>
        <ol class="log">
          <li v-for="(part, i) in 4" :key="part" :class="{ on: i <= step, ok: i < step }">
            <template v-if="i === 0">Read <b>links.csv</b></template>
            <template v-else-if="i === 1">Split the work between <b>4 agents</b></template>
            <template v-else-if="i === 2">Check <b>318 pages</b></template>
            <template v-else>Write the redirects</template>
          </li>
        </ol>
        <div class="ask" :class="{ hid: !asks }">
          <p><i class="hand" /><b>Allow send_email?</b></p>
          <p>To the whole company: “The docs have a new address.”</p>
          <div class="bt">
            <button type="button" class="b1" @click="decide('Approved once. The email was sent.')">
              Approve
            </button>
            <button
              type="button"
              class="b2"
              @click="decide('Denied. The site has moved, and no email was sent.')"
            >
              Deny
            </button>
          </div>
        </div>
        <p class="wn" role="status">{{ note }}</p>
      </div>
    </div>
  </section>
</template>
