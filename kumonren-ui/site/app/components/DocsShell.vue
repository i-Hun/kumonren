<script setup lang="ts">
import '~/assets/css/docs.css'

const { data: groups } = await useFetch('/api/menu', { key: 'menu' })
const route = useRoute()
const open = ref(false)
watch(
  () => route.path,
  () => (open.value = false),
)
</script>

<template>
  <div class="wrap docs">
    <div class="side" :class="{ open }">
      <form class="find" role="search" action="/kumonren/docs/search/">
        <label for="find">Search the documentation</label>
        <input id="find" name="q" type="search" autocomplete="off" />
      </form>
      <button class="toggle" type="button" :aria-expanded="open" @click="open = !open">
        Contents
      </button>
      <nav aria-label="Documentation">
        <template v-for="{ name, links } in groups" :key="name">
          <h2>{{ name }}</h2>
          <ul>
            <li v-if="name === 'Guide'"><NuxtLink to="/docs">Overview</NuxtLink></li>
            <li v-for="{ path, title } in links" :key="path">
              <NuxtLink :to="path">{{ title }}</NuxtLink>
            </li>
          </ul>
        </template>
      </nav>
    </div>
    <slot />
  </div>
</template>
