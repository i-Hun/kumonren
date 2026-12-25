<script setup lang="ts">
import type { Address } from '~/types/chat'
import { sizeText, type Attached } from '~/utils/attached'
import { filePath } from '~/utils/conversationApi'

defineProps<{ address: Address; files: Attached[]; label: string }>()
</script>

<template>
  <ul class="flex min-w-0 flex-wrap gap-2" :aria-label="label">
    <li v-for="file in files" :key="file.id" class="min-w-0">
      <a
        :href="filePath(address, file.id)"
        :download="file.name"
        class="flex items-center gap-2 rounded-md border border-default bg-default px-2.5 py-1.5 text-sm hover:bg-elevated"
      >
        <UIcon name="i-lucide-file-down" class="size-4 shrink-0 text-lead" />
        <span class="min-w-0 truncate font-medium">{{ file.name }}</span>
        <span class="shrink-0 text-muted">{{ sizeText(file.bytes) }}</span>
      </a>
    </li>
  </ul>
</template>
