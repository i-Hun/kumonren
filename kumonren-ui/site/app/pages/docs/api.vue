<script setup lang="ts">
useSeoMeta({ title: 'API, Kumonren', ogTitle: 'API' })
const { data: groups } = await useFetch('/api/operations', { key: 'operations' })
</script>

<template>
  <DocsShell>
    <main id="main" class="page-of-docs prose">
      <h1>API</h1>
      <p>
        Programs use these operations with a key of a person or a team. They stay as they are, but
        an answer may get more fields and values: ignore those that you do not know. The full
        description is an OpenAPI file: <a href="/kumonren/openapi.json">openapi.json</a>. It also
        has the operations of the web UI, which are internal and may change without notice.
      </p>
      <p>
        With the same key the hub answers as an OpenAI API at <code>/v1</code>. Other programs reach
        it as an MCP server at <code>/mcp</code>, through the address of a schedule at
        <code>/hooks</code> and with a company directory over SCIM 2.0 at <code>/scim/v2</code>.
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
