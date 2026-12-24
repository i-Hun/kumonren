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
    ? 'You are signed out at once, and only another administrator can let you in again.'
    : 'Their sessions end now, and they lose every role. You can let them in again, but the roles do not come back.',
)

/** Reads the list. Nobody but an administrator may, so nobody else asks. A
 * problem that is already shown stays: it is about what the person did. */
async function load() {
  if (!session.administrator) return
  const read = await outcome(api.GET('/api/v1/people'))
  refused.value = !read.ok && read.code === 'forbidden'
  if (read.ok) people.value = read.data.people
  else if (!refused.value) problem.value ||= problemText(read)
}

function ask(person: Person) {
  asked.value = person
  asking.value = true
}

async function shutOut() {
  asking.value = false
  if (asked.value) await change(asked.value, false)
}

async function change(person: Person, admitted: boolean) {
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
    // The common words for `forbidden` speak of a scope, and here is none.
    problem.value = answer.code === 'forbidden' ? onlyAdministrators : problemText(answer)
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
}

useWhenSignedIn(() => {
  problem.value = ''
  done.value = ''
  return load()
})
</script>

<template>
  <ScrollPage title="People">
    <p v-if="!decides" :role="refused ? 'alert' : undefined">
      {{ onlyAdministrators }}
    </p>
    <template v-else>
      <UInput
        v-if="many"
        v-model="words"
        type="search"
        aria-label="Find by name or subject"
        placeholder="Find by name or subject"
        class="w-full"
      />
      <!-- In sight also from the end of a long list. -->
      <p v-if="done" role="status" class="sticky top-0 z-10 bg-default py-2 wrap-anywhere">
        {{ done }}
      </p>
      <p v-if="problem" role="alert" class="sticky top-0 z-10 bg-default py-2 text-error">
        {{ problem }}
      </p>
      <p v-if="people && !found.length">Nobody was found.</p>
      <section v-if="waiting.length">
        <h2 class="text-lg font-semibold text-highlighted">
          Waiting for you ({{ waiting.length }})
        </h2>
        <ul class="divide-y divide-default">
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
      </section>
      <section v-if="others.length">
        <h2 v-if="waiting.length" class="text-lg font-semibold text-highlighted">Everybody else</h2>
        <ul class="divide-y divide-default">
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
      </section>
      <UModal
        v-model:open="asking"
        :title="`Shut out ${asked?.name}?`"
        :description="consequence"
        :close="false"
        :ui="{ title: 'wrap-anywhere', footer: 'justify-end' }"
      >
        <template #footer>
          <UButton color="neutral" variant="subtle" @click="asking = false">Cancel</UButton>
          <UButton color="error" @click="shutOut">Shut out</UButton>
        </template>
      </UModal>
    </template>
  </ScrollPage>
</template>
