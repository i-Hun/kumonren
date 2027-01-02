<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { WikiDraft } from '~/components/WikiForm.vue'
import type { paths } from '~/types/api'
import { teamPath } from '~/utils/teamSpace'

type Page = paths['/api/v1/wiki/pages/{id}']['get']['responses'][200]['content']['application/json']

const { team = undefined } = defineProps<{ team?: string }>()
const api = useHub()
const route = useRoute()
const router = useRouter()
const id = computed(() => String((route.params as { id?: string }).id ?? ''))
const params = computed(() => ({ path: { id: id.value }, query: team ? { team } : undefined }))
const page = ref<Page>()
const draft = ref<WikiDraft | null>(null)
const draftVersion = ref(0)
const problem = shallowRef<() => string>()
const busy = ref(false)
const deleting = ref(false)
let left = false
onBeforeUnmount(() => (left = true))

const current = computed(() => page.value?.history[0])
const newer = computed(
  () => draft.value && current.value && current.value.version !== draftVersion.value,
)
const earlier = computed(() => page.value?.history.slice(1) ?? [])
const list = computed(() => {
  if (team) return teamPath(team, 'wiki')
  return page.value?.team ? { path: '/wiki', query: { team: page.value.team } } : '/wiki'
})

async function load() {
  const answer = await outcome(api.GET('/api/v1/wiki/pages/{id}', { params: params.value }))
  if (left) return false
  page.value = answer.ok ? answer.data : undefined
  problem.value = answer.ok ? undefined : () => problemText(answer)
  return answer.ok
}

function edit() {
  if (!current.value) return
  problem.value = undefined
  draftVersion.value = current.value.version
  draft.value = {
    title: current.value.title,
    statements: current.value.statements.map(({ text, source }) => ({ text, source })),
  }
}

async function save() {
  if (!draft.value || busy.value) return
  busy.value = true
  if (!current.value) {
    // Retry a failed read without sending another change.
    await load()
    busy.value = false
    return
  }
  const done = await outcome(
    api.PUT('/api/v1/wiki/pages/{id}', {
      params: params.value,
      body: { seen: current.value.version, ...draft.value },
    }),
  )
  if (left) return
  if (!done.ok && done.status !== 409) {
    problem.value = () => problemText(done)
  } else if (await load()) {
    if (done.ok) draft.value = null
    else problem.value = () => problemText(done)
  } else {
    const reason = problem.value
    problem.value = () =>
      t('library.reloadFailed', {
        result: done.ok ? t('library.changesSaved') : problemText(done),
        reason: reason?.(),
      })
  }
  busy.value = false
}

async function remove() {
  busy.value = true
  const done = await outcome(api.DELETE('/api/v1/wiki/pages/{id}', { params: params.value }))
  if (left) return
  busy.value = false
  deleting.value = false
  if (done.ok) await router.push(list.value)
  else problem.value = () => problemText(done)
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="current?.title ?? t('library.wiki')">
    <UButton :to="list" color="neutral" variant="link" icon="i-lucide-arrow-left" class="px-0">
      {{ t('library.allPages') }}
    </UButton>
    <ErrorNote v-if="problem" :text="problem()" />
    <p v-if="!page && !problem" role="status" class="text-muted">{{ t('library.loading') }}</p>
    <template v-if="page && current">
      <p class="text-sm text-muted">
        {{ page.kind === 'person' ? t('library.person') : t('library.project') }} ·
        {{ page.team ? t('library.teamByName', { name: page.team }) : t('library.private') }}
        <template v-if="page.agent"
          >· {{ t('library.forAgent', { agent: agentWords(page.agent) }) }}</template
        >
        ·
        {{
          t('library.versionConfirmed', {
            version: numberText(current.version),
            when: dateTime(page.confirmed_at),
          })
        }}
      </p>

      <template v-if="!draft || newer">
        <p v-if="!current.statements.length" role="status">{{ t('library.pageEmpty') }}</p>
        <ul v-else :aria-label="t('library.statements')" class="max-w-prose space-y-4">
          <li v-for="(one, index) in current.statements" :key="index">
            <p class="wrap-anywhere whitespace-pre-wrap">{{ one.text }}</p>
            <p class="text-sm wrap-anywhere text-muted">
              {{ t('library.source') }}
              <WikiSource :source="one.source" :personal="page.team === null" />
              <template v-if="one.by_person">{{ t('library.writtenByPerson') }}</template>
            </p>
          </li>
        </ul>
        <div v-if="!draft && (page.may_edit || page.may_delete)" class="flex gap-2.5">
          <UButton v-if="page.may_edit" icon="i-lucide-pencil" @click="edit">{{
            t('library.edit')
          }}</UButton>
          <UButton
            v-if="page.may_delete"
            color="neutral"
            variant="outline"
            icon="i-lucide-trash-2"
            @click="deleting = true"
          >
            {{ t('library.delete') }}
          </UButton>
        </div>
      </template>
    </template>

    <WikiForm
      v-if="draft"
      v-model="draft"
      :submit="
        !current
          ? t('library.reloadPage')
          : newer
            ? t('library.replaceVersion', { version: numberText(current.version) })
            : t('library.save')
      "
      :busy="busy"
      :inert="busy"
      @save="save"
      @cancel="draft = null"
    >
      <p v-if="newer" class="max-w-prose">
        {{ t('library.draftNotice') }}
      </p>
    </WikiForm>

    <WikiSharing
      v-if="!draft && page?.team === null && page.kind === 'project' && !page.agent"
      :key="page.id"
      :page="page.id"
    />

    <PageSection v-if="earlier.length" :title="t('library.earlierVersions')">
      <ol class="space-y-2">
        <li v-for="one in earlier" :key="one.version">
          <UCollapsible>
            <UButton color="neutral" variant="ghost" trailing-icon="i-lucide-chevron-down">
              {{
                t('library.versionDate', {
                  version: numberText(one.version),
                  when: dateTime(one.written_at),
                })
              }},
              {{
                one.author === null ? t('library.automatic') : one.author || t('library.formerUser')
              }}
            </UButton>
            <template #content>
              <div class="space-y-2 px-3 py-2">
                <p class="font-semibold wrap-anywhere">{{ one.title }}</p>
                <p v-for="(held, index) in one.statements" :key="index" class="wrap-anywhere">
                  {{ held.text }}
                  <span class="text-sm text-muted"
                    >(<WikiSource :source="held.source" :personal="page?.team === null" />)</span
                  >
                </p>
              </div>
            </template>
          </UCollapsible>
        </li>
      </ol>
    </PageSection>

    <UModal
      v-model:open="deleting"
      :title="t('library.deletePage')"
      :description="t('library.deletionNotice')"
    >
      <template #body>
        <div class="flex justify-end gap-2.5">
          <UButton color="neutral" variant="outline" @click="deleting = false">{{
            t('library.cancel')
          }}</UButton>
          <UButton :loading="busy" @click="remove">{{ t('library.deletePermanently') }}</UButton>
        </div>
      </template>
    </UModal>
  </ScrollPage>
</template>
