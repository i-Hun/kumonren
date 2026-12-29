<script setup lang="ts">
import MiniSearch from 'minisearch'

useSeoMeta({ title: 'Search, Kumonren', robots: 'noindex' })

interface Entry {
  id: string
  title: string
  heading: string
  text: string
}

const query = ref('')
const failed = ref(false)
const entries = shallowRef<Map<string, Entry>>()
let index: MiniSearch<Entry> | undefined

const results = computed(() => {
  const words = query.value.trim()
  if (!words || !entries.value) return []
  return index!
    .search(words)
    .slice(0, 30)
    .map(({ id, terms }) => ({ ...entries.value!.get(id)!, terms }))
})

/** The words around the first match. */
function excerpt({ text, terms }: Entry & { terms: string[] }) {
  const lower = text.toLowerCase()
  const found = terms.map((term) => lower.indexOf(term)).filter((at) => at >= 0)
  const start = Math.max(0, (found.length ? Math.min(...found) : 0) - 60)
  const from = start && text.indexOf(' ', start) + 1
  return `${from ? '… ' : ''}${text.slice(from, from + 200)}${text.length > from + 200 ? ' …' : ''}`
}

async function load() {
  failed.value = false
  try {
    const all = await $fetch<Entry[]>('/kumonren/search.json')
    index = new MiniSearch({
      fields: ['title', 'heading', 'text'],
      searchOptions: {
        boost: { title: 3, heading: 2 },
        prefix: true,
        fuzzy: 0.15,
        combineWith: 'AND',
      },
    })
    index.addAll(all)
    entries.value = new Map(all.map((one) => [one.id, one]))
  } catch {
    failed.value = true
  }
}

onMounted(load)

// The address of a search can be shared. A prerendered page gets the query of its
// address only after it is mounted, so the route is watched.
const route = useRoute()
const router = useRouter()
watch(
  () => route.query.q,
  (words) => (query.value = typeof words === 'string' ? words : ''),
  { immediate: true },
)
// Words that a person typed before the page was ready are in the field already.
onBeforeMount(() => {
  const typed = document.querySelector<HTMLInputElement>('#query')?.value
  if (typed) query.value = typed
})
watch(query, (words) => {
  if (words !== (route.query.q ?? '')) void router.replace({ query: words ? { q: words } : {} })
})
</script>

<template>
  <DocsShell>
    <main id="main" class="page-of-docs search">
      <h1>Search</h1>
      <label for="query">Words to look for</label>
      <input id="query" v-model="query" type="search" autocomplete="off" />
      <p v-if="failed" role="alert">
        The search did not load. <button class="b2" type="button" @click="load">Try again</button>
      </p>
      <p v-else class="count" role="status">
        <template v-if="!query.trim()">Every page of the documentation is searched.</template>
        <template v-else-if="!entries">Loading the documentation…</template>
        <template v-else-if="!results.length">Nothing found. Try fewer words.</template>
        <template v-else-if="results.length === 30">The best 30 results</template>
        <template v-else>{{ results.length }} found</template>
      </p>
      <ol>
        <li v-for="one in results" :key="one.id">
          <a :href="`/kumonren${one.id}`">
            <b>{{ one.heading }}</b><span v-if="one.title !== one.heading">{{ one.title }}</span>
          </a>
          <p>{{ excerpt(one) }}</p>
        </li>
      </ol>
    </main>
  </DocsShell>
</template>
