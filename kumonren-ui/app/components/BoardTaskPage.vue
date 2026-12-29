<script setup lang="ts">
import { t } from '~/utils/i18n'

defineProps<{ board: BoardAdapter; id: string }>()
const taskTitle = ref<string>()
const title = computed(() => taskTitle.value ?? t('boards.task'))
const missing = ref(false)
useHead({ title: () => `${title.value} · Kumonren` })
</script>

<template>
  <NotFound v-if="missing" />
  <PageFrame v-else :title="title">
    <div
      class="overflow-y-auto px-4 py-5 md:px-8"
      role="region"
      :aria-label="t('boards.taskDetails')"
      tabindex="0"
    >
      <ULink :to="board.path" class="mb-5 inline-block">{{ board.title }}</ULink>
      <TaskContent :id="id" :board="board" @title="taskTitle = $event" @missing="missing = true" />
    </div>
  </PageFrame>
</template>
