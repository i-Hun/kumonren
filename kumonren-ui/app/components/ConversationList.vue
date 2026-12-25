<script setup lang="ts">
import type { ListedConversation } from '~/types/chat'
import { pathOf } from '~/utils/conversationApi'
import { byDay } from '~/utils/days'

const conversations = useConversationsStore()
// The day also ends in a tab that nobody touches.
const now = shallowRef(new Date())
const clock = setInterval(readClock, 60_000)
onBeforeUnmount(() => clearInterval(clock))
const days = computed(() => byDay(conversations.entries ?? [], now.value))

const list = useTemplateRef<HTMLElement>('list')
const readingOlder = ref(false)
/** The conversation whose dialog is open or was the last one, and its place. */
const chosen = shallowRef<{ entry: ListedConversation; place: number } | null>(null)
const renaming = ref(false)
const removing = ref(false)

const agentOf = ({ team }: ListedConversation) => (team ? `Team ${team}` : 'Personal agent')

function actions(entry: ListedConversation) {
  const choose = (dialog: Ref<boolean>) => () => {
    chosen.value = { entry, place: conversations.entries?.indexOf(entry) ?? 0 }
    dialog.value = true
  }
  return [
    { label: 'Rename', icon: 'i-lucide-pencil', onSelect: choose(renaming) },
    { label: 'Remove from list', icon: 'i-lucide-list-x', onSelect: choose(removing) },
  ]
}

/** The dialog that opens next takes the focus, and not the button of the menu. */
function leaveFocus(event: Event) {
  if (renaming.value || removing.value) event.preventDefault()
}

function focusRow(entry: ListedConversation | undefined, part: 'a' | 'button') {
  const rows = Array.from(list.value?.querySelectorAll<HTMLElement>('li') ?? [])
  const row = entry && rows.find(({ dataset }) => dataset.path === pathOf(entry))
  ;(row?.querySelector<HTMLElement>(part) ?? list.value)?.focus()
}

/** A row that goes under another day is drawn anew, and would lose the focus. */
async function readClock() {
  const focused = document.activeElement
  const path = focused?.closest('li')?.dataset.path
  now.value = new Date()
  await nextTick()
  if (!focused || focused.isConnected) return
  const entry = conversations.entries?.find((one) => pathOf(one) === path)
  if (entry) focusRow(entry, focused.matches('a') ? 'a' : 'button')
}

/** Back to the button of the conversation, or to the one that took its place. */
async function focusAfterDialog() {
  await nextTick()
  if (!chosen.value) return
  const { entry, place } = chosen.value
  const entries = conversations.entries ?? []
  const same = entries.find((other) => pathOf(other) === pathOf(entry))
  if (same) focusRow(same, 'button')
  else focusRow(entries[place] ?? entries.at(-1), 'a')
}

/** After the button has done its work it may be gone, and the focus with it. */
async function readFrom(button: EventTarget | null, read: () => Promise<void>) {
  const before = conversations.entries?.length ?? 0
  await read()
  await nextTick()
  // Not when the person has gone elsewhere meanwhile.
  if (document.activeElement !== button && document.activeElement !== document.body) return
  const first = conversations.entries?.[before]
  if (first) focusRow(first, 'a')
  else if (!(button as HTMLElement).isConnected) list.value?.focus()
}

async function showOlder(event: Event) {
  readingOlder.value = true
  await readFrom(event.currentTarget, conversations.more)
  readingOlder.value = false
}
</script>

<template>
  <nav ref="list" aria-label="Conversations" tabindex="-1" class="outline-none">
    <div
      v-if="conversations.problem"
      role="status"
      class="grid justify-items-start gap-1 px-4 py-3"
    >
      <p class="text-sm text-error">
        <UIcon name="i-lucide-circle-alert" class="mr-1.5 inline-block size-4 align-text-bottom" />
        {{ conversations.problem }}
      </p>
      <UButton
        color="neutral"
        variant="link"
        class="px-0"
        @click="readFrom($event.currentTarget, conversations.load)"
      >
        Try again
      </UButton>
    </div>
    <p v-else-if="!conversations.entries" class="px-4 py-3 text-muted">Loading…</p>
    <p v-else-if="conversations.entries.length === 0" class="px-4 py-3 text-muted">
      Your conversations will be here.
    </p>
    <template v-for="{ day, entries } in days" :key="day">
      <h2
        class="sticky top-0 z-1 border-b border-default bg-default px-4 py-2 text-sm font-semibold text-highlighted"
      >
        {{ day }}
      </h2>
      <ul>
        <li
          v-for="entry in entries"
          :key="pathOf(entry)"
          :data-path="pathOf(entry)"
          class="group relative flex min-w-0 items-center gap-0.5 border-b border-default pr-2 hover:bg-elevated has-aria-[current=page]:bg-selected"
        >
          <NuxtLink
            :to="pathOf(entry)"
            :title="entry.title"
            class="flex min-w-0 flex-1 gap-2.5 py-2 pl-4 -outline-offset-2"
            exact-active-class="before:absolute before:inset-y-0 before:left-0 before:w-0.75 before:bg-lead"
          >
            <FaceMark :name="agentOf(entry)" />
            <span class="grid min-w-0 flex-1">
              <span class="truncate text-sm font-medium text-highlighted">{{ entry.title }}</span>
              <span class="truncate text-sm text-muted">{{ agentOf(entry) }}</span>
            </span>
          </NuxtLink>
          <!-- Not modal: a dialog opens while the menu closes. -->
          <UDropdownMenu
            :items="actions(entry)"
            :modal="false"
            :content="{ align: 'end', onCloseAutoFocus: leaveFocus }"
          >
            <!-- Seen always, except where a mouse can point at the row. -->
            <UButton
              color="neutral"
              variant="ghost"
              icon="i-lucide-ellipsis"
              :aria-label="`Actions for ${entry.title}`"
              class="size-8 shrink-0 justify-center group-focus-within:opacity-100 group-hover:opacity-100 data-[state=open]:opacity-100 md:pointer-fine:opacity-0"
            />
          </UDropdownMenu>
        </li>
      </ul>
    </template>
    <UButton
      v-if="conversations.hasMore"
      color="neutral"
      variant="ghost"
      class="mt-1 px-2.5"
      @click="showOlder"
    >
      {{ readingOlder ? 'Loading…' : 'Show older' }}
    </UButton>
    <template v-if="chosen">
      <RenameConversation
        v-model:open="renaming"
        :entry="chosen.entry"
        @closed="focusAfterDialog"
      />
      <RemoveConversation
        v-model:open="removing"
        :entry="chosen.entry"
        @closed="focusAfterDialog"
      />
    </template>
  </nav>
</template>
