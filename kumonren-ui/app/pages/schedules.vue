<script setup lang="ts">
import type { Outcome } from '~/utils/outcome'
import type { Trigger } from '~/utils/triggers'

const api = useHub()
const triggers = ref<Trigger[]>()
const away = ref(true)
const problem = ref('')
const busy = ref(false)

/** Where a program sends its events. The secret is nowhere else, so it stays until the page is left. */
const made = ref<{ name: string; address: string; secret: string }>()

async function load() {
  const read = await outcome(api.GET('/api/v1/triggers'))
  if (read.ok) {
    triggers.value = read.data.triggers
    away.value = read.data.works_while_away
  } else problem.value = problemText(read)
}

/** One change at a time, and whether it was made. The list is read again either way. */
async function change(send: () => Promise<Outcome<unknown>>): Promise<boolean> {
  busy.value = true
  problem.value = ''
  const done = await send()
  if (!done.ok) problem.value = problemText(done)
  await load()
  busy.value = false
  return done.ok
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Schedules and events">
    <section class="space-y-3">
      <p class="max-w-prose">
        An agent starts on this at a time, or when another program sends an event. Each start is a
        message from you, with your rights and your limits.
      </p>
      <p v-if="!away" role="status">
        Kumonren may not work while you are away, so this starts only while you are signed in.
        <ULink to="/background" external>Change this</ULink>
      </p>
      <ErrorNote v-if="problem" :text="problem" />
    </section>

    <PageSection v-if="made" aria-label="Where the events go" :title="made.name">
      <p>Copy both into the program now. Kumonren cannot show the secret again.</p>
      <CopiedValue label="Address for the events" :value="made.address" />
      <CopiedValue label="Secret for the events" :value="made.secret" />
    </PageSection>

    <PageSection title="Yours">
      <p v-if="triggers && !triggers.length">Nothing starts on its own yet.</p>
      <ul v-else class="divide-y divide-default border-y border-default">
        <TriggerItem
          v-for="entry in triggers"
          :key="entry.id"
          :entry="entry"
          :busy="busy"
          :change="change"
        />
      </ul>
    </PageSection>

    <TriggerCreate :busy="busy" :change="change" @events="made = $event" />
  </ScrollPage>
</template>
