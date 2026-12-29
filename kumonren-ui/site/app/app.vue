<script setup lang="ts">
// Pages set their own titles; the preview picture is the same on each.
useSeoMeta({
  ogImage: `${useRuntimeConfig().public.url}/brand/cover.png`,
  ogImageWidth: 1280,
  ogImageHeight: 640,
  ogImageAlt: 'Kumonren. Run AI agents for your whole company.',
  twitterCard: 'summary_large_image',
})
</script>

<template>
  <a class="skip" href="#main">Skip to content</a>
  <SiteHeader />
  <NuxtPage />
  <SiteFooter />
</template>
