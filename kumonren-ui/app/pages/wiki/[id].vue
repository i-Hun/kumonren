<script setup lang="ts">
import type { WikiDraft } from '~/components/WikiForm.vue'
import type { paths } from '~/types/api'

type Page = paths['/api/v1/wiki/pages/{id}']['get']['responses'][200]['content']['application/json']

const api = useHub()
const route = useRoute()
const router = useRouter()
const id = computed(() => String((route.params as { id?: string }).id ?? ''))
const page = ref<Page>()
const draft = ref<WikiDraft | null>(null)
/** The version that the draft was made from. */
let seen = 0
const problem = ref('')
const busy = ref(false)
const deleting = ref(false)

const current = computed(() => page.value?.history[0])
const earlier = computed(() => page.value?.history.slice(1) ?? [])
const list = computed(() =>
  page.value?.team ? { path: '/wiki', query: { team: page.value.team } } : '/wiki',
)

async function load() {
  const answer = await outcome(
    api.GET('/api/v1/wiki/pages/{id}', { params: { path: { id: id.value } } }),
  )
  page.value = answer.ok ? answer.data : undefined
  problem.value = answer.ok ? '' : problemText(answer)
}

function edit() {
  if (!current.value) return
  problem.value = ''
  seen = current.value.version
  draft.value = {
    title: current.value.title,
    statements: current.value.statements.map(({ text, source }) => ({ text, source })),
  }
}

async function save() {
  if (!draft.value) return
  busy.value = true
  const done = await outcome(
    api.PUT('/api/v1/wiki/pages/{id}', {
      params: { path: { id: id.value } },
      body: { seen, ...draft.value },
    }),
  )
  if (done.ok) {
    draft.value = null
    await load()
  } else {
    // What was typed stays in the form; a second save goes over what changed meanwhile.
    if (done.status === 409) {
      await load()
      if (current.value) seen = current.value.version
    }
    problem.value = problemText(done)
  }
  busy.value = false
}

async function remove() {
  busy.value = true
  const done = await outcome(
    api.DELETE('/api/v1/wiki/pages/{id}', { params: { path: { id: id.value } } }),
  )
  busy.value = false
  deleting.value = false
  if (done.ok) await router.push(list.value)
  else problem.value = problemText(done)
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="current?.title ?? 'Wiki'">
    <UButton :to="list" color="neutral" variant="link" icon="i-lucide-arrow-left" class="px-0">
      All pages
    </UButton>
    <ErrorNote v-if="problem" :text="problem" />
    <p v-if="!page && !problem" role="status" class="text-muted">Loading…</p>
    <template v-if="page && current">
      <p class="text-sm text-muted">
        {{ page.kind === 'person' ? 'Person' : 'Project' }} ·
        {{ page.team ? `team ${page.team}` : 'only you see it' }}
        <template v-if="page.agent">· for agent {{ page.agent }}</template>
        · version {{ current.version }} · confirmed {{ dateTime(page.confirmed_at) }}
      </p>

      <WikiForm
        v-if="draft"
        v-model="draft"
        submit="Save"
        :busy="busy"
        @save="save"
        @cancel="draft = null"
      />
      <template v-else>
        <p v-if="!current.statements.length" role="status">This page says nothing yet.</p>
        <ul v-else aria-label="Statements" class="max-w-prose space-y-4">
          <li v-for="(one, index) in current.statements" :key="index">
            <p class="wrap-anywhere whitespace-pre-wrap">{{ one.text }}</p>
            <p class="text-sm wrap-anywhere text-muted">
              Source: {{ one.source }}
              <template v-if="one.by_person">· written by a person</template>
            </p>
          </li>
        </ul>
        <div v-if="page.may_edit || page.may_delete" class="flex gap-2.5">
          <UButton v-if="page.may_edit" icon="i-lucide-pencil" @click="edit">Edit</UButton>
          <UButton
            v-if="page.may_delete"
            color="neutral"
            variant="outline"
            icon="i-lucide-trash-2"
            @click="deleting = true"
          >
            Delete
          </UButton>
        </div>
      </template>

      <PageSection v-if="earlier.length" title="Earlier versions">
        <ol class="space-y-2">
          <li v-for="one in earlier" :key="one.version">
            <UCollapsible>
              <UButton color="neutral" variant="ghost" trailing-icon="i-lucide-chevron-down">
                Version {{ one.version }}, {{ dateTime(one.written_at) }},
                {{ one.author === null ? 'automatic' : one.author || 'someone who is gone' }}
              </UButton>
              <template #content>
                <div class="space-y-2 px-3 py-2">
                  <p class="font-semibold wrap-anywhere">{{ one.title }}</p>
                  <p v-for="(held, index) in one.statements" :key="index" class="wrap-anywhere">
                    {{ held.text }}
                    <span class="text-sm text-muted">({{ held.source }})</span>
                  </p>
                </div>
              </template>
            </UCollapsible>
          </li>
        </ol>
      </PageSection>
    </template>

    <UModal
      v-model:open="deleting"
      title="Delete this page?"
      description="All its versions go. It is not made again by itself."
    >
      <template #body>
        <div class="flex justify-end gap-2.5">
          <UButton color="neutral" variant="outline" @click="deleting = false">Cancel</UButton>
          <UButton :loading="busy" @click="remove">Delete for good</UButton>
        </div>
      </template>
    </UModal>
  </ScrollPage>
</template>
