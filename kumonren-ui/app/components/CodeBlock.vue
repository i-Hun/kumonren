<script setup lang="ts">
/** Code in a reply, as it was written, with a button that copies it. */
const { code, language = '' } = defineProps<{ code: string; language?: string }>()

const copied = ref(false)
const refused = ref(false)
watch(
  () => code,
  () => (copied.value = refused.value = false),
)

async function copy() {
  try {
    await navigator.clipboard.writeText(code)
    copied.value = true
  } catch {
    refused.value = true
  }
}
</script>

<template>
  <div class="min-w-0 space-y-1">
    <div class="rounded-lg bg-elevated">
      <div class="flex items-center justify-between gap-2 px-3 pt-1">
        <span class="text-xs text-muted">{{ language }}</span>
        <UButton
          icon="i-lucide-copy"
          color="neutral"
          variant="ghost"
          size="xs"
          aria-label="Copy code"
          @click="copy"
        >
          {{ copied ? 'Copied' : 'Copy' }}
        </UButton>
      </div>
      <pre
        class="overflow-x-auto px-3 pt-1 pb-3 font-mono text-xs"
        tabindex="0"
        role="region"
        :aria-label="language ? `Code, ${language}` : 'Code'"
      ><code v-text="code" /></pre>
    </div>
    <ErrorNote
      v-if="refused"
      text="The browser did not allow copying. Select the text and copy it."
    />
  </div>
</template>
