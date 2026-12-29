<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { ChatFile } from '~/types/chat'
import { sizeText } from '~/utils/attached'

const props = defineProps<{
  board: BoardAdapter
  task: string
  /** The last read of the card. An agent may attach while the page is open. */
  read?: unknown
}>()

const files = shallowRef<ChatFile[]>([])
const problem = shallowRef<() => string>()
const busy = ref(false)
const picker = useTemplateRef<HTMLInputElement>('picker')

const unread = shallowRef<() => string>()

async function load() {
  const read = await props.board.files(props.task)
  if (read.ok) files.value = read.data.files
  unread.value = read.ok ? undefined : () => problemText(read)
}

async function remove(file: ChatFile) {
  busy.value = true
  const done = await props.board.removeFile(props.task, file.id)
  problem.value = done.ok
    ? undefined
    : () => t('boardTools.fileRefused', { name: file.name, reason: problemText(done) })
  await load()
  busy.value = false
}

watch(() => props.read, load)

async function attach(event: Event) {
  const input = event.target as HTMLInputElement
  const chosen = [...(input.files ?? [])]
  input.value = ''
  busy.value = true
  problem.value = undefined
  let refused: (() => string) | undefined
  for (const file of chosen) {
    const kept = await props.board.upload(props.task, file)
    if (!kept.ok)
      refused = () => t('boardTools.fileRefused', { name: file.name, reason: problemText(kept) })
  }
  await load()
  if (refused) problem.value = refused
  busy.value = false
}

useWhenSignedIn(load)
</script>

<template>
  <PageSection :title="t('boardTools.files')">
    <ul
      v-if="files.length"
      class="flex min-w-0 flex-wrap gap-2"
      :aria-label="t('boardTools.cardFiles')"
    >
      <li v-for="file in files" :key="file.id" class="flex min-w-0 items-center gap-1">
        <a
          :href="board.filePath(task, file.id)"
          :download="file.name"
          class="flex items-center gap-2 rounded-md border border-default bg-default px-2.5 py-1.5 text-sm hover:bg-elevated"
        >
          <UIcon name="i-lucide-file-down" class="size-4 shrink-0 text-lead" />
          <span class="min-w-0 truncate font-medium">{{ file.name }}</span>
          <span class="shrink-0 text-muted">{{ sizeText(file.bytes) }}</span>
        </a>
        <UButton
          color="neutral"
          variant="ghost"
          icon="i-lucide-x"
          :disabled="busy"
          :aria-label="t('boardTools.removeFile', { name: file.name })"
          @click="remove(file)"
        />
      </li>
    </ul>
    <input
      ref="picker"
      type="file"
      multiple
      class="hidden"
      :aria-label="t('boardTools.filesToAttach')"
      @change="attach"
    />
    <UButton color="neutral" variant="outline" :loading="busy" @click="picker?.click()">
      {{ t('boardTools.attachFile') }}
    </UButton>
    <ErrorNote v-if="problem" :text="problem()" />
    <ErrorNote v-if="unread" :text="unread()" />
  </PageSection>
</template>
