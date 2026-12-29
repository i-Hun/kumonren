<script setup lang="ts">
import '~/assets/css/pages.css'

useSeoMeta({ title: 'Web interface, Kumonren', ogTitle: 'The web interface of Kumonren' })

const screens = [
  {
    name: 'conversation',
    title: 'An agent asks before it sends',
    text: 'The conversation shows the steps, their cost and the exact text that waits for your answer.',
    width: 1440,
    alt: 'A conversation with a table of dead links. Below it a red frame asks “Allow send?” with the text of the message and the buttons Deny and Approve.',
  },
  {
    name: 'board',
    title: 'Your own board',
    text: 'Cards for you and for your agent. What the agent finished waits in Review until you accept it.',
    width: 1880,
    alt: 'A board with the columns Drafts, To do, Running, Blocked, Review and Done. Two cards wait in Review.',
  },
  {
    name: 'agent',
    title: 'An agent is one text file',
    text: 'Start from a template, name the tools and skills it may use and save a draft.',
    width: 1440,
    alt: 'The editor of the agent “coder” with the text of AGENT.md on the left and a list of tools on the right.',
  },
]
</script>

<template>
  <main id="main" class="wrap sheet">
    <h1>The web interface</h1>
    <p class="lead-in">
      Pictures of the current version, taken automatically from a new installation. The tasks are
      examples, and a script answers in place of a model. The interface is in English and Russian.
    </p>
    <figure v-for="{ name, title, text, width, alt } in screens" :key="name" class="screen">
      <figcaption>
        <h2>{{ title }}</h2>
        <p>{{ text }}</p>
      </figcaption>
      <a :href="`/kumonren/pictures/${name}.png`">
        <img :src="`/kumonren/pictures/${name}.png`" :width="width" height="900" :alt="alt" />
      </a>
    </figure>
  </main>
</template>
