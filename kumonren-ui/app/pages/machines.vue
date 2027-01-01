<script setup lang="ts">
import { t } from '~/utils/i18n'
import { machineName, machineSeen, type Machine } from '~/utils/machines'
import type { Failure } from '~/utils/outcome'

const api = useHub()
const machines = ref<Machine[]>()
const problem = shallowRef<Failure | 'copy'>()
const busy = ref(false)
/** The machine that the person is about to revoke and has to confirm. */
const chosen = ref<string>()
const name = ref('')
/** Its credential is nowhere else, so it stays until the page is left. */
const made = ref<{ name: string; credential: string }>()
const copied = ref(false)

const install = `umask 077; cat > credential   # paste it, Enter, Ctrl-D
kumonren-cli machine install ${window.location.origin} < credential
rm credential`

async function load() {
  const read = await outcome(api.GET('/api/v1/machines'))
  if (read.ok) machines.value = read.data.machines
  else problem.value ??= read
}

async function revoke(id: string) {
  busy.value = true
  problem.value = undefined
  const done = await outcome(api.DELETE('/api/v1/machines/{id}', { params: { path: { id } } }))
  if (done.ok) chosen.value = undefined
  else problem.value = done
  await load()
  busy.value = false
}

async function register() {
  const wanted = name.value.trim()
  if (!wanted || busy.value) return
  busy.value = true
  problem.value = undefined
  const answer = await outcome(api.POST('/api/v1/machines', { body: { name: wanted } }))
  if (answer.ok) {
    made.value = { name: wanted, credential: answer.data.credential }
    copied.value = false
    name.value = ''
  } else problem.value = answer
  await load()
  busy.value = false
}

async function copy() {
  if (!made.value) return
  try {
    await navigator.clipboard.writeText(made.value.credential)
    copied.value = true
  } catch {
    problem.value = 'copy'
  }
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('admin.machines')">
    <section class="space-y-3">
      <p class="max-w-prose">{{ t('admin.machinesHint') }}</p>
      <ErrorNote
        v-if="problem"
        :text="problem === 'copy' ? t('admin.copyFailed') : problemText(problem)"
      />
    </section>

    <PageSection v-if="made" :aria-label="t('admin.machineCredential')" :title="made.name">
      <p>{{ t('admin.copyCredential') }}</p>
      <div class="flex gap-2">
        <UInput
          :model-value="made.credential"
          readonly
          :aria-label="t('admin.machineCredential')"
          class="grow font-mono"
        />
        <UButton icon="i-lucide-copy" @click="copy">{{
          copied ? t('admin.copied') : t('admin.copy')
        }}</UButton>
      </div>
      <p>{{ t('admin.machineInstall') }}</p>
      <pre
        class="overflow-x-auto rounded-md bg-elevated p-3 font-mono text-xs"
      ><code>{{ install }}</code></pre>
    </PageSection>

    <section>
      <p v-if="machines && !machines.length">{{ t('admin.noMachines') }}</p>
      <ul v-else-if="machines" class="divide-y divide-default border-y border-default">
        <li v-for="machine in machines" :key="machine.id" class="space-y-3 py-2.5 text-sm">
          <div class="flex flex-wrap items-center gap-2">
            <div class="min-w-0 grow">
              <span class="font-semibold break-words text-highlighted">{{
                machineName(machine)
              }}</span>
              <p class="text-muted">{{ machineSeen(machine) }}</p>
              <p class="font-mono text-xs break-all text-muted">{{ machine.id }}</p>
            </div>
            <UButton
              :aria-label="t('admin.revokeMachine', { name: machine.name || machine.id })"
              color="error"
              variant="outline"
              :disabled="busy"
              @click="chosen = machine.id"
            >
              {{ t('admin.revoke') }}
            </UButton>
          </div>
          <div v-if="chosen === machine.id" class="flex flex-wrap gap-2">
            <p class="grow">{{ t('admin.revokeMachineHint') }}</p>
            <UButton color="error" :disabled="busy" @click="revoke(machine.id)">{{
              t('admin.revokeForever')
            }}</UButton>
            <UButton color="neutral" variant="ghost" @click="chosen = undefined">{{
              t('admin.cancel')
            }}</UButton>
          </div>
        </li>
      </ul>
    </section>

    <PageSection :title="t('admin.newMachine')">
      <form class="grid max-w-xl gap-5" @submit.prevent="register">
        <UFormField :label="t('admin.name')" :help="t('admin.machineName')">
          <UInput
            v-model="name"
            class="w-full"
            maxlength="100"
            :placeholder="t('admin.machineExample')"
          />
        </UFormField>
        <div>
          <UButton type="submit" :loading="busy" :disabled="!name.trim()">{{
            t('admin.registerMachine')
          }}</UButton>
        </div>
      </form>
    </PageSection>
  </ScrollPage>
</template>
