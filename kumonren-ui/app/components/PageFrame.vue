<script setup lang="ts">
defineProps<{ title: string }>()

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
  <main class="grid h-dvh min-w-0 grid-rows-[auto_minmax(0,1fr)_auto]">
    <header
      class="flex min-h-14 flex-wrap items-center gap-3 border-b border-default px-3 py-1.5 md:px-6 md:py-3"
    >
      <USlideover
        v-model:open="menu"
        side="left"
        title="Menu"
        description="Pages and your account"
        :ui="{ content: 'max-w-[17rem]' }"
      >
        <UButton
          color="neutral"
          variant="ghost"
          icon="i-lucide-menu"
          aria-label="Menu"
          class="md:hidden"
        />
        <template #content>
          <SideMenu @click="closeAfterChoice" />
        </template>
      </USlideover>
      <h1 class="min-w-0 flex-1 truncate text-[1.0625rem] font-semibold text-highlighted">
        {{ title }}
      </h1>
      <UAlert v-if="failure" role="alert" color="error" variant="subtle" :description="failure" />
    </header>
    <slot />
  </main>
</template>
