<script setup lang="ts">
const path = useRoute().path.replace(/\/$/, '')
const { data: doc, error } = await useFetch('/api/doc', { key: path, query: { path } })
if (!doc.value) throw createError(error.value ?? { statusCode: 404, fatal: true })
useSeoMeta({ title: `${doc.value.title}, Kumonren`, ogTitle: doc.value.title })
</script>

<template>
  <DocsShell>
    <main v-if="doc" id="main" class="page-of-docs">
      <h1 :id="doc.id">{{ doc.title }}</h1>
      <nav v-if="doc.headings.length > 2" class="on-page" aria-label="On this page">
        <ul>
          <li v-for="{ id, text } in doc.headings" :key="id">
            <a :href="`#${id}`">{{ text }}</a>
          </li>
        </ul>
      </nav>
      <!-- eslint-disable-next-line vue/no-v-html -- Markdown of this repository, rendered by the build -->
      <article class="prose" v-html="doc.html" />
      <p class="source"><a :href="source(doc.file)">Source of this page on GitHub</a></p>
    </main>
  </DocsShell>
</template>
