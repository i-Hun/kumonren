<template>
  <footer>
    <div class="wrap">
      <NuxtLink class="brand" to="/"><BrandMark /><span>Kumonren</span></NuxtLink>
      <span>Apache-2.0. There is no paid edition.</span>
      <nav aria-label="Project">
        <NuxtLink to="/screens">Web interface</NuxtLink>
        <NuxtLink to="/gallery">Agents and recipes</NuxtLink>
        <NuxtLink to="/docs">Docs</NuxtLink>
        <NuxtLink to="/docs/architecture">Architecture</NuxtLink>
        <NuxtLink to="/changelog">Changelog</NuxtLink>
        <a :href="repository">GitHub</a>
      </nav>
    </div>
  </footer>
</template>
