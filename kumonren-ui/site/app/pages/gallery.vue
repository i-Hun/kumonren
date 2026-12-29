<script setup lang="ts">
import '~/assets/css/pages.css'

useSeoMeta({ title: 'Agents and recipes, Kumonren', ogTitle: 'Agents and recipes' })
const { data, error } = await useFetch('/api/gallery', { key: 'gallery' })
if (error.value) throw createError(error.value)
</script>

<template>
  <main v-if="data" id="main" class="wrap sheet">
    <h1>Agents and recipes</h1>
    <p class="lead-in">
      Agents that come with Kumonren, and commands that show it at work on your own computer.
    </p>
    <section id="agents">
      <h2>Agents to start from</h2>
      <p>
        An agent is one text file. On the page <b>Agents</b> of the web interface you choose one of
        these, give it a name and change what you like. The tools with <code>/*</code> stand for a
        tool server of your company, such as its tracker.
      </p>
      <article v-for="{ name, description, tools, text } in data.agents" :key="name" class="agent">
        <div>
          <h3>{{ name }}</h3>
          <p>{{ description }}</p>
          <ul aria-label="Tools">
            <li v-for="tool in tools" :key="tool">
              <code>{{ tool }}</code>
            </li>
          </ul>
        </div>
        <div>
          <CommandBlock :command="text" :name="`AGENT.md of ${name}`" />
        </div>
      </article>
    </section>
    <section id="recipes">
      <h2>Recipes to run</h2>
      <p>
        You need Linux 6.2 or newer, Docker 28 with Compose and a clone of the repository. The
        commands are those of the guide.
      </p>
      <article
        v-for="{ title, text, commands, page, model } in data.recipes"
        :key="title"
        class="recipe"
      >
        <h3>{{ title }}</h3>
        <p>
          {{ text }} <a :href="`/kumonren${page}`">Read the guide</a
          ><template v-if="model"
            >, <a href="/kumonren/docs/guide/operator/#models">connect a model</a></template
          >
        </p>
        <CommandBlock :command="commands" :name="title" />
      </article>
    </section>
  </main>
</template>
