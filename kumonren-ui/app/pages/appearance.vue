<script setup lang="ts">
import { isColor, mainColors } from '~/utils/look'

const color = useLook()
const mode = useColorMode()
const themes = [
  { value: 'light', label: 'Light', icon: 'i-lucide-sun' },
  { value: 'dark', label: 'Dark', icon: 'i-lucide-moon' },
  { value: 'system', label: 'As in the system', icon: 'i-lucide-monitor' },
]

const own = computed(() => !mainColors.some(({ hex }) => hex === color.value))
const typed = ref(color.value)
const full = (value: string) => `#${value.trim().replace(/^#/, '')}`.toLowerCase()
const wrong = computed(() => !isColor(full(typed.value)))
const problem = useId()
watch(color, (now) => {
  if (full(typed.value) !== now.toLowerCase()) typed.value = now
})
function type(value: string) {
  typed.value = value
  if (isColor(full(value))) color.value = full(value)
}

const chip =
  'relative flex min-h-11 cursor-pointer items-center gap-2.5 rounded-lg border px-3 font-medium has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-lead'
const state = (on: boolean) =>
  on ? 'border-lead bg-selected text-highlighted' : 'border-default hover:bg-elevated'
</script>

<template>
  <ScrollPage title="Appearance">
    <p class="text-muted">It changes at once, only for you. This browser remembers it.</p>
    <PageSection title="Main color">
      <p class="max-w-prose text-sm text-muted">
        Buttons, the chosen row, links and the tone of the menu follow it. Text on it always stays
        readable.
      </p>
      <fieldset>
        <legend class="sr-only">Main color</legend>
        <div class="grid grid-cols-2 gap-2 sm:grid-cols-4">
          <label v-for="one in mainColors" :key="one.hex" :class="[chip, state(color === one.hex)]">
            <input v-model="color" type="radio" name="color" :value="one.hex" class="sr-only" />
            <span
              class="size-6 shrink-0 rounded-full ring ring-default ring-inset"
              :style="{ backgroundColor: one.hex }"
            />
            {{ one.name }}
            <UIcon
              v-if="color === one.hex"
              name="i-lucide-check"
              class="ml-auto size-4.5 text-lead"
            />
          </label>
        </div>
      </fieldset>
      <div class="flex flex-wrap items-center gap-x-3 gap-y-2">
        <label for="own-color" class="font-medium text-highlighted">Your own color</label>
        <span
          class="flex items-center gap-2 rounded-lg border p-1"
          :class="own ? 'border-lead bg-selected' : 'border-default'"
        >
          <input v-model="color" type="color" aria-label="Pick a color" class="size-8" />
          <UInput
            id="own-color"
            :model-value="typed"
            maxlength="7"
            spellcheck="false"
            autocomplete="off"
            class="w-28"
            :aria-invalid="wrong"
            :aria-describedby="wrong ? problem : undefined"
            :ui="{ base: 'font-mono' }"
            @update:model-value="type(String($event))"
          />
        </span>
        <span v-if="wrong" :id="problem" role="alert" class="flex items-center gap-1.5 text-error">
          <UIcon name="i-lucide-circle-alert" class="size-4" />
          Six digits, like #1a5fe0
        </span>
      </div>
    </PageSection>
    <PageSection title="Theme">
      <fieldset class="flex flex-wrap gap-2">
        <legend class="sr-only">Theme</legend>
        <label
          v-for="theme in themes"
          :key="theme.value"
          :class="[chip, state(mode.preference === theme.value)]"
        >
          <input
            v-model="mode.preference"
            type="radio"
            name="theme"
            :value="theme.value"
            class="sr-only"
          />
          <UIcon
            :name="theme.icon"
            class="size-4.5"
            :class="mode.preference === theme.value ? 'text-lead' : 'text-muted'"
          />
          {{ theme.label }}
        </label>
      </fieldset>
    </PageSection>
    <PageSection title="How it looks">
      <div class="max-w-xl overflow-hidden rounded-xl border border-default">
        <div class="relative border-b border-default bg-selected py-2.5 pr-4 pl-6">
          <span class="absolute inset-y-0 left-0 w-0.75 bg-lead" />
          <span class="text-sm font-semibold text-highlighted">The row that you chose</span>
        </div>
        <div class="border-b border-default px-6 py-2.5">
          <StatusLine :cost="{ settled_micro: 0, held_micro: 0 }" />
        </div>
        <div class="flex flex-wrap items-center gap-x-4 gap-y-2 px-6 py-3">
          <UButton>Approve</UButton>
          <UButton color="neutral" variant="outline">Deny</UButton>
          <ULink to="/">Open a conversation</ULink>
        </div>
      </div>
      <p class="max-w-prose text-sm text-muted">
        Red does not follow the main color. It always means that something waits for you or failed.
      </p>
    </PageSection>
  </ScrollPage>
</template>
