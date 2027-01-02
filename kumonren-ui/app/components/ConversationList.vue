<script setup lang="ts">
import type { ListedConversation } from '~/types/chat'
import { pathOf, teamConversationPath } from '~/utils/conversationApi'
import { grouped, stepParts, rowTime, relativeTime } from '~/utils/conversationGroups'
import { numberText, t } from '~/utils/i18n'
import { costText } from '~/utils/money'

const { team = undefined } = defineProps<{ team?: string }>()
const conversations = useConversationsStore()
const current = computed(() => conversations.team === (team ?? null))
const entries = computed(() => (current.value ? conversations.entries : null))
// The day also ends in a tab that nobody touches, and with it what a time says.
const now = shallowRef(new Date())
const clock = setInterval(() => (now.value = new Date()), 60_000)
onBeforeUnmount(() => clearInterval(clock))
const groups = computed(() =>
  grouped(entries.value ?? [], current.value ? conversations.active : []),
)
/** In the order of the screen. */
const rows = computed(() => groups.value.flatMap(({ entries }) => entries))

const list = useTemplateRef<HTMLElement>('list')
const readingOlder = ref(false)
/** The conversation whose dialog is open or was the last one, and its place. */
const chosen = shallowRef<{ entry: ListedConversation; place: number } | null>(null)
const renaming = ref(false)
const removing = ref(false)

watch(
  () => team,
  () => {
    renaming.value = removing.value = false
    chosen.value = null
  },
)

const agentOf = ({ team }: ListedConversation) =>
  team ? t('chat.team', { team }) : t('chat.personalAgent')

function actions(entry: ListedConversation) {
  const choose = (dialog: Ref<boolean>) => () => {
    chosen.value = { entry, place: rows.value.indexOf(entry) }
    dialog.value = true
  }
  return [
    { label: t('chat.rename'), icon: 'i-lucide-pencil', onSelect: choose(renaming) },
    { label: t('chat.removeFromList'), icon: 'i-lucide-list-x', onSelect: choose(removing) },
  ]
}

/** The dialog that opens next takes the focus, and not the button of the menu. */
function leaveFocus(event: Event) {
  if (renaming.value || removing.value) event.preventDefault()
}

function focusRow(entry: ListedConversation | undefined, part: 'a' | 'button') {
  const items = Array.from(list.value?.querySelectorAll<HTMLElement>('li') ?? [])
  const row = entry && items.find(({ dataset }) => dataset.path === pathOf(entry))
  ;(row?.querySelector<HTMLElement>(part) ?? list.value)?.focus()
}

/** A row that goes to another group is moved or drawn anew, and would lose the focus. */
watch(groups, async () => {
  const focused = document.activeElement
  const path = focused?.closest('li')?.dataset.path
  if (!path || !list.value?.contains(focused)) return
  const part = focused?.matches('a') ? 'a' : 'button'
  await nextTick()
  if (document.activeElement === focused) return
  // Not when the person has gone elsewhere meanwhile.
  if (document.activeElement !== document.body) return
  const entry = rows.value.find((one) => pathOf(one) === path)
  if (entry) focusRow(entry, part)
})

/** Back to the button of the conversation, or to the one that took its place. */
async function focusAfterDialog() {
  await nextTick()
  if (!chosen.value) return
  const { entry, place } = chosen.value
  const entries = rows.value
  const same = entries.find((other) => pathOf(other) === pathOf(entry))
  if (same) focusRow(same, 'button')
  else focusRow(entries[place] ?? entries.at(-1), 'a')
}

/** After the button has done its work it may be gone, and the focus with it. */
async function readFrom(button: EventTarget | null, read: () => Promise<void>) {
  const before = entries.value?.length ?? 0
  await read()
  await nextTick()
  // Not when the person has gone elsewhere meanwhile.
  if (document.activeElement !== button && document.activeElement !== document.body) return
  const first = entries.value?.[before]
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
  <nav
    ref="list"
    :aria-label="t('chat.conversations')"
    tabindex="-1"
    class="flex flex-col outline-none"
  >
    <ConversationSearch :disabled="team !== undefined">
      <div
        v-if="current && conversations.problem"
        role="status"
        class="grid justify-items-start gap-1 px-4 py-3"
      >
        <p class="text-sm text-error">
          <UIcon
            name="i-lucide-circle-alert"
            class="mr-1.5 inline-block size-4 align-text-bottom"
          />
          {{ conversations.problem }}
        </p>
        <UButton
          color="neutral"
          variant="link"
          class="px-0"
          @click="readFrom($event.currentTarget, () => conversations.load(team ?? null))"
        >
          {{ t('chat.tryAgain') }}
        </UButton>
      </div>
      <p v-else-if="!entries" class="px-4 py-3 text-muted">{{ t('chat.loading') }}</p>
      <p v-else-if="entries.length === 0" class="px-4 py-3 text-muted">
        {{ t('chat.emptyList') }}
      </p>
      <template v-for="{ header, kind, entries: groupEntries } in groups" :key="kind">
        <h2
          v-if="header"
          class="sticky top-0 z-1 flex items-center gap-2 border-b border-default bg-default px-4 py-2 text-sm font-semibold"
          :class="kind === 'waiting' ? 'text-error' : 'text-highlighted'"
        >
          <UIcon v-if="kind === 'waiting'" name="i-lucide-hand" class="size-4" />
          {{ header }}
          <span v-if="kind !== 'rest'" class="font-normal tabular-nums">{{
            numberText(groupEntries.length)
          }}</span>
        </h2>
        <ul>
          <li
            v-for="entry in groupEntries"
            :key="pathOf(entry)"
            :data-path="pathOf(entry)"
            class="group relative flex min-w-0 items-center gap-0.5 border-b border-default pr-2 hover:bg-elevated has-aria-[current=page]:bg-selected"
          >
            <span
              v-if="entry.unread"
              aria-hidden="true"
              class="absolute top-1/2 left-1.5 size-2 -translate-y-1/2 rounded-full bg-lead"
            />
            <NuxtLink
              :to="team ? teamConversationPath(team, entry.name) : pathOf(entry)"
              :title="entry.title"
              class="flex min-w-0 flex-1 gap-2.5 py-2 pl-4 -outline-offset-2"
              exact-active-class="before:absolute before:inset-y-0 before:left-0 before:w-0.75 before:bg-lead"
            >
              <FaceMark :name="agentOf(entry)" />
              <span class="grid min-w-0 flex-1">
                <span v-if="entry.unread" class="sr-only">{{ t('chat.unread') }}</span>
                <span class="flex min-w-0 items-baseline gap-2">
                  <span class="min-w-0 flex-1 truncate text-sm font-medium text-highlighted">{{
                    entry.title
                  }}</span>
                  <time
                    :datetime="entry.last_message_at"
                    :title="relativeTime(entry.last_message_at, now)"
                    class="shrink-0 text-xs text-muted"
                    >{{ rowTime(entry.last_message_at, now) }}</time
                  >
                </span>
                <span
                  v-if="entry.step"
                  class="flex min-w-0 items-center gap-1.5 text-sm"
                  :class="entry.state === 'waiting' ? 'text-error' : 'text-lead'"
                >
                  <UIcon
                    v-if="entry.state === 'waiting'"
                    name="i-lucide-hand"
                    class="size-4 shrink-0"
                  />
                  <UIcon
                    v-else
                    name="i-lucide-loader-circle"
                    class="size-4 shrink-0 motion-safe:animate-spin"
                  />
                  <span class="truncate">
                    <template v-for="(part, i) in stepParts(entry.step)" :key="i">
                      <code v-if="i === 1 && part" class="font-mono">{{ part }}</code>
                      <template v-else>{{ part }}</template>
                    </template>
                  </span>
                </span>
                <span
                  v-else-if="entry.state === 'failed'"
                  class="flex items-center gap-1.5 text-sm text-error"
                >
                  <UIcon name="i-lucide-circle-alert" class="size-4 shrink-0" />
                  {{ t('chat.failed') }}
                </span>
                <span class="flex min-w-0 gap-2 text-sm text-muted">
                  <span class="min-w-0 flex-1 truncate"
                    >{{ agentOf(entry)
                    }}<template v-if="entry.agent">, {{ agentWords(entry.agent) }}</template
                    ><template v-if="entry.channel != null"
                      >, {{ t('chat.inChannel', { channel: entry.channel }) }}</template
                    ></span
                  >
                  <span v-if="entry.step" class="shrink-0 tabular-nums">{{
                    costText(entry.cost)
                  }}</span>
                </span>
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
                :aria-label="t('chat.actions', { title: entry.title })"
                class="size-8 shrink-0 justify-center group-focus-within:opacity-100 group-hover:opacity-100 data-[state=open]:opacity-100 md:pointer-fine:opacity-0"
              />
            </UDropdownMenu>
          </li>
        </ul>
      </template>
      <UButton
        v-if="current && conversations.hasMore"
        color="neutral"
        variant="ghost"
        class="mt-1 px-2.5"
        @click="showOlder"
      >
        {{ readingOlder ? t('chat.loading') : t('chat.older') }}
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
    </ConversationSearch>
  </nav>
</template>
