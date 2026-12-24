<script setup lang="ts">
import type { components } from '~/types/api'

type Person = components['schemas']['PersonAccess']

const onlyAdministrators = 'Only an administrator decides who may enter.'

const api = useHubApi()
const { state, me, administrator, load: loadSession } = useSession()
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

const decides = computed(() => administrator.value && !refused.value)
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
  asked.value?.id === me.value?.id
    ? 'You are signed out at once, and only another administrator can let you in again.'
    : 'Their sessions end now, and they lose every role. You can let them in again, but the roles do not come back.',
)

/** Reads the list. A problem that is already shown stays: it is about what the
 * person did. */
async function load() {
  const { data, error, response } = await api.GET('/api/v1/people')
  refused.value = response.status === 403
  if (data) people.value = data.people
  else if (!refused.value) problem.value ||= problemText(error, response.status)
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
  const { data, error, response } = await api.PUT('/api/v1/people/{id}/access', {
    params: { path: { id: person.id } },
    body: { admitted },
  })
  if (!data) {
    // The common words for `forbidden` speak of a scope, and here is none.
    const forbidden = typeof error === 'object' && error.error === 'forbidden'
    problem.value = forbidden ? onlyAdministrators : problemText(error, response.status)
    await load()
  } else if (data.id === me.value?.id && data.access === 'shut_out') {
    await loadSession()
  } else {
    people.value = people.value?.map((one) => (one.id === data.id ? data : one))
    done.value = admitted ? `${data.name} may sign in now.` : `${data.name} is shut out.`
  }
  running.value = undefined
}

// Nobody else may read the list, so it is asked for only when the session says
// that this person decides.
watch(
  () => state.value === 'in' && administrator.value,
  (may) => {
    if (may) void load()
  },
  { immediate: true },
)
</script>

<template>
  <SignedIn>
    <div class="space-y-8">
      <h1 class="text-2xl font-semibold text-highlighted">People</h1>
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
          <h2 class="text-lg font-semibold text-highlighted">People</h2>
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
      </template>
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
    </div>
  </SignedIn>
</template>
