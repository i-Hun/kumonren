<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { components } from '~/types/api'
import type { Failure, Outcome } from '~/utils/outcome'

type Person = components['schemas']['PersonAccess']
type Change = 'in' | 'out' | 'operator' | 'auditor'

const onlyAdministrators = computed(() => t('admin.peopleAdmin'))

const api = useHub()
const session = useSessionStore()
const people = ref<Person[]>()
/** The hub refused: the person has lost the role meanwhile. */
const refused = ref(false)
const words = ref('')
const problem = shallowRef<Failure>()
const done = shallowRef<string>()
const running = ref<{ id: string; change: Change }>()
/** Whom the question is about. It stays while the dialog closes. */
const asked = ref<Person>()
const asking = ref(false)
/** The person said yes to the question, and the dialog closes. */
const agreed = ref(false)
const doneLine = ref<HTMLElement>()
const problemLine = ref<HTMLElement>()
const pinned = 'sticky top-0 z-10 bg-default py-2'

const sees = computed(() => session.reviews && !refused.value)
/** Only an administrator changes anything here. */
const decides = computed(() => session.administrator && !refused.value)
const many = computed(() => (people.value?.length ?? 0) > 10)
const found = computed(() => {
  const wanted = many.value ? words.value.trim().toLowerCase() : ''
  return (people.value ?? []).filter((person) =>
    [person.name, person.subject].some((text) => text.toLowerCase().includes(wanted)),
  )
})
/** With one provider its address says nothing. */
const severalIssuers = computed(
  () => new Set((people.value ?? []).map((one) => one.issuer)).size > 1,
)
const waiting = computed(() => found.value.filter((person) => person.access === 'waiting'))
const others = computed(() => found.value.filter((person) => person.access !== 'waiting'))
const consequence = computed(() =>
  asked.value?.id === session.person?.id ? t('admin.selfDenied') : t('admin.otherDenied'),
)

/** Reads the list. Only an administrator, an operator and an auditor may, so
 * nobody else asks. A problem that is already shown stays: it is about what the
 * person did. */
async function load() {
  if (!session.reviews) return
  const read = await outcome(api.GET('/api/v1/people'))
  refused.value = !read.ok && read.code === 'forbidden'
  if (read.ok) people.value = read.data.people
  // The session knows the right too, and the menu goes by it.
  else if (refused.value) await session.load()
  else problem.value ??= read
}

/** Reads the list with nothing said before. */
function open() {
  problem.value = undefined
  done.value = undefined
  return load()
}

async function tryAgain() {
  await open()
  if (problem.value) await focusNews()
}

/** The pressed button waits or is gone, so the focus goes to what happened. */
async function focusNews() {
  await nextTick()
  const news = problemLine.value ?? (done.value ? doneLine.value : undefined)
  news?.focus({ preventScroll: true })
}

/** The dialog would give the focus back to the button that opened it. After a
 * yes it belongs to the news, which may have come before the dialog was gone. */
function leaveDialog(event: Event) {
  if (!agreed.value) return
  event.preventDefault()
  if (!running.value) void focusNews()
}

function ask(person: Person) {
  asked.value = person
  agreed.value = false
  asking.value = true
}

async function shutOut() {
  // A second click while the dialog closes.
  if (!asking.value) return
  asking.value = false
  agreed.value = true
  if (asked.value) await change(asked.value, false)
}

function change(person: Person, admitted: boolean) {
  return send(
    person,
    admitted ? 'in' : 'out',
    () =>
      outcome(
        api.PUT('/api/v1/people/{id}/access', {
          params: { path: { id: person.id } },
          body: { admitted },
        }),
      ),
    ({ name }) => (admitted ? t('admin.canSignIn', { name }) : t('admin.isDenied', { name })),
  )
}

function makeOperator(person: Person, operator: boolean) {
  return send(
    person,
    'operator',
    () =>
      outcome(
        api.PUT('/api/v1/people/{id}/operator', {
          params: { path: { id: person.id } },
          body: { operator },
        }),
      ),
    ({ name }) => (operator ? t('admin.isOperator', { name }) : t('admin.isNoOperator', { name })),
  )
}

function makeAuditor(person: Person, auditor: boolean) {
  return send(
    person,
    'auditor',
    () =>
      outcome(
        api.PUT('/api/v1/people/{id}/auditor', {
          params: { path: { id: person.id } },
          body: { auditor },
        }),
      ),
    ({ name }) => (auditor ? t('admin.isAuditor', { name }) : t('admin.isNoAuditor', { name })),
  )
}

async function send(
  person: Person,
  what: Change,
  put: () => Promise<Outcome<Person>>,
  told: (now: Person) => string,
) {
  if (running.value) return
  running.value = { id: person.id, change: what }
  problem.value = undefined
  done.value = undefined
  const answer = await put()
  if (!answer.ok) {
    refused.value = answer.code === 'forbidden'
    problem.value = answer
    if (refused.value) await session.load()
    await load()
  } else if (answer.data.id === session.person?.id && what === 'out') {
    // The session is over, and the hub leads to the sign-in.
    await session.load()
  } else {
    const now = answer.data
    people.value = people.value?.map((one) => (one.id === now.id ? now : one))
    done.value = told(now)
  }
  running.value = undefined
  await focusNews()
}

useWhenSignedIn(open)
</script>

<template>
  <ScrollPage :title="t('admin.people')">
    <!-- Always there: a screen reader tells a change of the text, not a new line.
         In sight also from the end of a long list. -->
    <p
      ref="doneLine"
      role="status"
      tabindex="-1"
      :class="done ? [pinned, 'wrap-anywhere'] : 'sr-only'"
    >
      <template v-if="done">{{ done }}</template>
    </p>
    <p v-if="!sees && refused" ref="problemLine" role="alert" tabindex="-1">
      {{ onlyAdministrators }}
    </p>
    <p v-else-if="!sees">{{ onlyAdministrators }}</p>
    <template v-else>
      <UInput
        v-if="many"
        v-model="words"
        type="search"
        :aria-label="t('admin.searchPerson')"
        :placeholder="t('admin.searchPerson')"
        class="w-full"
      />
      <p
        v-if="problem"
        ref="problemLine"
        role="alert"
        tabindex="-1"
        :class="[pinned, 'text-error']"
      >
        <UIcon
          name="i-lucide-circle-alert"
          class="mr-1.5 inline-block size-5 align-text-bottom"
        />{{ problem.code === 'forbidden' ? onlyAdministrators : problemText(problem) }}
      </p>
      <template v-if="!people">
        <UButton v-if="problem" color="neutral" variant="outline" @click="tryAgain">
          {{ t('admin.tryAgain') }}
        </UButton>
        <p v-else role="status" class="text-center text-muted">{{ t('admin.loading') }}</p>
      </template>
      <p v-if="people && !found.length">{{ t('admin.noPerson') }}</p>
      <PageSection v-if="waiting.length">
        <h2 class="flex items-center gap-2 text-lg font-semibold text-highlighted">
          <UIcon name="i-lucide-hand" class="size-5 shrink-0 text-error" />
          {{ t('admin.waitingCount', { n: numberText(waiting.length) }) }}
        </h2>
        <ul class="divide-y divide-default border-y border-default">
          <PersonRow
            v-for="person in waiting"
            :key="person.id"
            :person="person"
            :issuer="severalIssuers ? person.issuer : undefined"
            :running="running?.id === person.id ? running.change : undefined"
            :waits="!!running"
            :readonly="!decides"
            @let-in="change(person, true)"
            @shut-out="ask(person)"
            @operator="makeOperator(person, $event)"
            @auditor="makeAuditor(person, $event)"
          />
        </ul>
      </PageSection>
      <PageSection v-if="others.length" :title="waiting.length ? t('admin.others') : undefined">
        <ul class="divide-y divide-default border-y border-default">
          <PersonRow
            v-for="person in others"
            :key="person.id"
            :person="person"
            :issuer="severalIssuers ? person.issuer : undefined"
            :running="running?.id === person.id ? running.change : undefined"
            :waits="!!running"
            :readonly="!decides"
            @let-in="change(person, true)"
            @shut-out="ask(person)"
            @operator="makeOperator(person, $event)"
            @auditor="makeAuditor(person, $event)"
          />
        </ul>
      </PageSection>
      <UModal
        v-model:open="asking"
        :title="t('admin.confirmDeny', { name: asked?.name ?? '' })"
        :description="consequence"
        :close="false"
        :content="{ onCloseAutoFocus: leaveDialog }"
        :ui="{ title: 'wrap-anywhere', footer: 'justify-end' }"
      >
        <template #footer>
          <UButton color="neutral" variant="outline" @click="asking = false">{{
            t('admin.cancel')
          }}</UButton>
          <UButton color="error" @click="shutOut">{{ t('admin.shut') }}</UButton>
        </template>
      </UModal>
    </template>
  </ScrollPage>
</template>
