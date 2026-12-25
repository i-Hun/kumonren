<script setup lang="ts">
const team = ref('')
const valid = computed(() => /^[a-z0-9-]{1,63}$/.test(team.value.trim()))

async function show() {
  if (valid.value) await navigateTo(`/teams/${team.value.trim()}/board`)
}
</script>

<template>
  <ScrollPage title="Boards">
    <section class="space-y-3">
      <form class="flex gap-2" @submit.prevent="show">
        <UInput v-model="team" aria-label="Name of the team" placeholder="name" />
        <UButton type="submit" :disabled="!valid">Open the board</UButton>
      </form>
      <p class="text-sm text-muted">Lowercase letters, digits and hyphens.</p>
    </section>
  </ScrollPage>
</template>
