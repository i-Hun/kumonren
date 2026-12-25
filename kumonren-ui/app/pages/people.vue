<script setup lang="ts">
import type { components } from '~/types/api'

type Person = components['schemas']['PersonAccess']

const onlyAdministrators = 'Only an administrator decides who may enter.'

const api = useHub()
const session = useSessionStore()
const people = ref<Person[]>()
/** The hub refused: the person is not an administrator any more. */
const refused = ref(false)
const words = ref('')
const problem = ref('')
const done = ref('')
const running = ref<{ id: string; change: 'in' | 'out' }>()
/** Whom the question is about. It stays while the dialog closes. */
const asked = ref<Person>()
const asking = ref(false)
/** The person said yes to the question, and the dialog closes. */
const agreed = ref(false)
const doneLine = ref<HTMLElement>()
const problemLine = ref<HTMLElement>()
const pinned = 'sticky top-0 z-10 bg-default py-2'

const decides = computed(() => session.administrator && !refused.value)
const many = computed(() => (people.value?.length ?? 0) > 10)
const found = computed(() => {
  const wanted = many.value ? words.value.trim().toLowerCase() : ''
  return (people.value ?? []).filter((person) =>
    [person.name, person.subject].some((text) => text.toLowerCase().includes(wanted)),
  )
})
const waiting = computed(() => found.value.filter((person) => person.access === 'waiting'))
const others = computed(() => found.value.filter((person) => person.access !== 'waiting'))
const consequence = computed(() =>
  asked.value?.id === session.person?.id
    ? 'You are signed out at once, your keys for programs are revoked, and only another administrator can let you in again.'
    : 'Their sessions end now, their keys for programs are revoked, and they lose every role. You can let them in again, but the keys and roles do not come back.',
)

/** Reads the list. Nobody but an administrator may, so nobody else asks. A
 * problem that is already shown stays: it is about what the person did. */
async function load() {
  if (!session.administrator) return
  const read = await outcome(api.GET('/api/v1/people'))
  refused.value = !read.ok && read.code === 'forbidden'
  if (read.ok) people.value = read.data.people
  // The session knows the right too, and the menu goes by it.
  else if (refused.value) await session.load()
  else problem.value ||= problemText(read)
}

/** Reads the list with nothing said before. */
function open() {
  problem.value = ''
  done.value = ''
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

async function change(person: Person, admitted: boolean) {
  if (running.value) return
  running.value = { id: person.id, change: admitted ? 'in' : 'out' }
  problem.value = ''
  done.value = ''
  const answer = await outcome(
    api.PUT('/api/v1/people/{id}/access', {
      params: { path: { id: person.id } },
      body: { admitted },
    }),
  )
  if (!answer.ok) {
    refused.value = answer.code === 'forbidden'
    // The common words for `forbidden` speak of a scope, and here is none.
    problem.value = refused.value ? onlyAdministrators : problemText(answer)
    if (refused.value) await session.load()
    await load()
  } else if (answer.data.id === session.person?.id && !admitted) {
    // The session is over, and the hub leads to the sign-in.
    await session.load()
  } else {
    const now = answer.data
    people.value = people.value?.map((one) => (one.id === now.id ? now : one))
    done.value = admitted ? `${now.name} may sign in now.` : `${now.name} is shut out.`
  }
  running.value = undefined
  await focusNews()
}

useWhenSignedIn(open)
</script>

<template>
  <ScrollPage title="People">
    <!-- Always there: a screen reader tells a change of the text, not a new line.
         In sight also from the end of a long list. -->
    <p
      ref="doneLine"
      role="status"
      tabindex="-1"
      :class="done ? [pinned, 'wrap-anywhere'] : 'sr-only'"
    >
      {{ done }}
    </p>
    <p v-if="!decides && refused" ref="problemLine" role="alert" tabindex="-1">
      {{ onlyAdministrators }}
    </p>
    <p v-else-if="!decides">{{ onlyAdministrators }}</p>
    <template v-else>
      <UInput
        v-if="many"
        v-model="words"
        type="search"
        aria-label="Find by name or subject"
        placeholder="Find by name or subject"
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
        />{{ problem }}
      </p>
      <template v-if="!people">
        <UButton v-if="problem" color="neutral" variant="outline" @click="tryAgain">
          Try again
        </UButton>
        <p v-else role="status" class="text-center text-muted">Loading…</p>
      </template>
      <p v-if="people && !found.length">Nobody was found.</p>
      <PageSection v-if="waiting.length">
        <h2 class="flex items-center gap-2 text-lg font-semibold text-highlighted">
          <UIcon name="i-lucide-hand" class="size-5 shrink-0 text-error" />
          Waiting for you ({{ waiting.length }})
        </h2>
        <ul class="divide-y divide-default border-y border-default">
          <PersonRow
            v-for="person in waiting"
            :key="person.id"
            :person="person"
            :running="running?.id === person.id ? running.change : undefined"
            :waits="!!running"
            @let-in="change(person, true)"
            @shut-out="ask(person)"
          />
        </ul>
      </PageSection>
      <PageSection v-if="others.length" :title="waiting.length ? 'Everybody else' : undefined">
        <ul class="divide-y divide-default border-y border-default">
          <PersonRow
            v-for="person in others"
            :key="person.id"
            :person="person"
            :running="running?.id === person.id ? running.change : undefined"
            :waits="!!running"
            @let-in="change(person, true)"
            @shut-out="ask(person)"
          />
        </ul>
      </PageSection>
      <UModal
        v-model:open="asking"
        :title="`Shut out ${asked?.name}?`"
        :description="consequence"
        :close="false"
        :content="{ onCloseAutoFocus: leaveDialog }"
        :ui="{ title: 'wrap-anywhere', footer: 'justify-end' }"
      >
        <template #footer>
          <UButton color="neutral" variant="outline" @click="asking = false">Cancel</UButton>
          <UButton color="error" @click="shutOut">Shut out</UButton>
        </template>
      </UModal>
    </template>
  </ScrollPage>
</template>
