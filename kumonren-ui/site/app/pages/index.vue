<script setup lang="ts">
import '~/assets/css/home.css'

const title = 'Kumonren, the open-source enterprise harness for AI agents'
const description =
  'Run AI agents for your whole company on your own servers: team boards, a team wiki, parallel agents, rights, approvals, sandboxes and budgets. Open source, written in Gleam.'
useSeoMeta({ title, description, ogTitle: title, ogDescription: description, ogType: 'website' })
</script>

<template>
  <main id="main">
    <HomeHero />
    <HomeIndex />
    <HomeBoards />
    <HomeParallel />
    <HomeWiki />
    <HomeAutonomy />
    <HomeRights />
    <section id="guard">
      <div class="wrap duo">
        <HomeSandbox />
        <HomeBudget />
      </div>
    </section>
    <HomeHubs />
    <HomeChannels />
    <HomeEngine />
    <HomeMore />
    <HomeInstall />
  </main>
</template>
