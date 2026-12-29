<script setup lang="ts">
useSeoMeta({ title: 'API, Kumonren', ogTitle: 'API' })
const { data: groups } = await useFetch('/api/operations', { key: 'operations' })
</script>

<template>
  <DocsShell>
    <main id="main" class="page-of-docs prose">
      <h1>API</h1>
      <p>
        Everything that the web UI does goes through this API. Programs use it with a key of a
        person or a team. The full description with every field is an OpenAPI file:
        <a href="/kumonren/openapi.json">openapi.json</a>.
      </p>
      <section v-for="{ name, operations } in groups" :key="name">
        <h2 :id="name">{{ name }}</h2>
        <ul class="operations">
          <li v-for="{ method, path, summary } in operations" :key="method + path">
            <code
              ><b>{{ method }}</b> {{ path }}</code
            >
            <span>{{ summary }}</span>
          </li>
        </ul>
      </section>
      <p class="source"><a :href="source('docs/openapi.json')">Source of this page on GitHub</a></p>
    </main>
  </DocsShell>
</template>
