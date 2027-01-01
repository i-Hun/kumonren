<script setup lang="ts">
import { useUnattended } from '~/composables/useUnattended'
import { t } from '~/utils/i18n'
import { machineName, machineSeen, type Machine } from '~/utils/machines'

/** The machine of the person where the agent can run commands in one stored conversation. */
const { name } = defineProps<{ name: string }>()

const api = useHub()
const toast = useToast()
const unattended = useUnattended()
const path = computed(() => ({ params: { path: { name } } }))
const machines = shallowRef<Machine[]>([])
/** Empty: none. `undefined`: not read yet, or this conversation cannot have one. */
const chosen = ref<string>()
const failed = ref(false)

async function load(headers: Record<string, string> = {}) {
  const mine = await outcome(api.GET('/api/v1/machines', { headers }))
  machines.value = mine.ok ? mine.data.machines : []
  failed.value = !mine.ok
  // Most people have none and need no second request.
  if (!machines.value.length) return
  const here = await outcome(api.GET('/api/v1/sessions/{name}/machine', { ...path.value, headers }))
  chosen.value = here.ok ? here.data.id : undefined
  failed.value = !here.ok && here.status !== 404
}

async function choose(id: string) {
  if (id === chosen.value) return
  const done = await outcome(
    api.PUT('/api/v1/sessions/{name}/machine', { ...path.value, body: { id } }),
  )
  if (!done.ok) {
    toast.add({
      title: t('admin.machineNotChosen'),
      description: problemText(done),
      color: 'error',
      icon: 'i-lucide-circle-alert',
    })
  }
  await load()
}

const label = computed(() => {
  if (!machines.value.length || chosen.value === undefined) return
  const machine = machines.value.find(({ id }) => id === chosen.value)
  return machine ? machineName(machine) : t('admin.machineNone')
})
const items = computed(() => {
  const one = (id: string, title: string, description?: string) => ({
    label: title,
    description,
    type: 'checkbox' as const,
    checked: chosen.value === id,
    onUpdateChecked: () => void choose(id),
  })
  return [
    [
      { label: t('admin.machineHere'), type: 'label' as const },
      one('', t('admin.machineNone')),
      ...machines.value.map((machine) =>
        one(machine.id, machineName(machine), machineSeen(machine)),
      ),
    ],
    [{ label: t('admin.machines'), to: '/machines' }],
  ]
})

useWhenSignedIn(() => load(unattended()))
</script>

<template>
  <UButton
    v-if="failed"
    color="error"
    variant="ghost"
    icon="i-lucide-rotate-cw"
    :label="t('admin.machinesNotRead')"
    @click="load()"
  />
  <UDropdownMenu
    v-else-if="label"
    :items="items"
    :content="{ align: 'start', side: 'top' }"
    :ui="{
      content: 'w-80',
      itemLabel: 'whitespace-normal wrap-anywhere',
      itemDescription: 'whitespace-normal',
      label: 'text-muted',
    }"
    @update:open="$event && load()"
  >
    <UButton
      color="neutral"
      variant="ghost"
      icon="i-lucide-laptop"
      trailing-icon="i-lucide-chevron-down"
      :label="label"
      :aria-label="t('admin.machineInConversation', { name: label })"
      class="max-w-full min-w-0"
    />
  </UDropdownMenu>
</template>
