<template>
  <UContainer class="py-8">
    <header class="mb-8 flex items-center gap-2">
      <UIcon name="i-lucide-cloud" class="size-6 text-primary" />
      <span class="font-semibold text-highlighted">Kumoren</span>
      <nav class="ml-6 flex gap-4">
        <ULink to="/teams">Teams</ULink>
        <ULink to="/skills">Skills</ULink>
        <ULink to="/proposals">Proposed changes</ULink>
        <ULink to="/connections">Your accounts</ULink>
      </nav>
    </header>
    <main>
      <slot />
    </main>
  </UContainer>
</template>
