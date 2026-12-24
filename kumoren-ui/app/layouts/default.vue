<script setup lang="ts">
const { state, administrator, load } = useSession()
onMounted(load)
</script>

<template>
  <UContainer class="py-8">
    <header class="mb-8 flex flex-wrap items-center gap-2">
      <UIcon name="i-lucide-cloud" class="size-6 text-primary" />
      <span class="font-semibold text-highlighted">Kumoren</span>
      <nav class="flex flex-wrap gap-x-4 sm:ml-6">
        <ULink to="/skills">Skills</ULink>
        <ULink to="/proposals">Proposed changes</ULink>
        <ULink v-if="state === 'in' && administrator" to="/people">People</ULink>
      </nav>
    </header>
    <main>
      <slot />
    </main>
  </UContainer>
</template>
