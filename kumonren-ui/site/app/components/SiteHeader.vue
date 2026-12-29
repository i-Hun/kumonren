<template>
  <header class="bar">
    <NuxtLink class="brand" to="/"><BrandMark /><span>Kumonren</span></NuxtLink>
    <nav aria-label="Main">
      <NuxtLink class="x" to="/#boards">Features</NuxtLink>
      <NuxtLink to="/docs">Docs</NuxtLink>
      <a :href="repository">GitHub</a>
    </nav>
  </header>
</template>
