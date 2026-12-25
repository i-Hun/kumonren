<script setup lang="ts">
/** `large` for a page with a name of its own; a conversation has a line of its text. */
const { large = false } = defineProps<{ title: string; large?: boolean }>()

const menu = ref(false)
const route = useRoute()
const failure = useSignInFailure()

watch(
  () => route.fullPath,
  () => (menu.value = false),
)
/** Also when the page of the link is the open one, and the address does not change. */
function closeAfterChoice({ target }: MouseEvent) {
  if ((target as Element).closest('a')) menu.value = false
}
</script>

<template>
  <main class="grid h-dvh min-w-0 grid-cols-1 grid-rows-[auto_minmax(0,1fr)_auto]">
    <header
      class="px-4 md:px-6"
      :class="large ? 'pt-3 md:pt-10' : 'border-b border-default py-1.5 md:py-3'"
    >
      <div class="mx-auto flex min-h-10 max-w-column flex-wrap items-center gap-3">
        <USlideover
          v-model:open="menu"
          side="left"
          title="Menu"
          description="Pages and your account"
          :ui="{ content: 'max-w-menu' }"
        >
          <UButton
            color="neutral"
            variant="ghost"
            icon="i-lucide-menu"
            aria-label="Menu"
            class="-ml-1.5 md:hidden"
          />
          <template #content>
            <SideMenu @click="closeAfterChoice" />
          </template>
        </USlideover>
        <h1
          class="min-w-0 flex-1 text-highlighted"
          :class="
            large ? 'text-2xl font-extrabold wrap-anywhere' : 'truncate text-base font-semibold'
          "
        >
          {{ title }}
        </h1>
        <ErrorNote v-if="failure" :text="failure" />
      </div>
    </header>
    <slot />
  </main>
</template>
