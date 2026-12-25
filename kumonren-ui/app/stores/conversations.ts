import { defineStore } from 'pinia'
import type { Address, ListedConversation } from '~/types/chat'
import {
  listConversations,
  pathOf,
  removeConversation,
  renameConversation,
} from '~/utils/conversationApi'
import { problemText, type Outcome } from '~/utils/outcome'

/** The list of one person, so that a late answer to another is dropped. */
interface Listing {
  reading: Promise<void> | null
  readAgain: boolean
  /** Pages that are shown, and that the next reading shall bring. */
  open: number
  wanted: number
  /** Titles and removals that the hub confirmed: a reading from before is old. */
  changes: number
}

const newListing = (): Listing => ({
  reading: null,
  readAgain: false,
  open: 0,
  wanted: 1,
  changes: 0,
})

/** The conversations of the person, newest first. It shows only what the hub says. */
export const useConversationsStore = defineStore('conversations', () => {
  /** `null` until the hub has answered. */
  const entries = shallowRef<ListedConversation[] | null>(null)
  const nextCursor = ref<string | null>(null)
  const loading = ref(false)
  /** Why the list may be old. */
  const problem = ref<string | null>(null)
  const hasMore = computed(() => nextCursor.value !== null)
  let listing = newListing()

  /** Another person is here, or nobody. */
  function forget() {
    listing = newListing()
    entries.value = null
    nextCursor.value = null
    loading.value = false
    problem.value = null
  }

  /** Many calls at once lead to one more reading, and it starts after the last call. */
  function load(): Promise<void> {
    return read(listing, false)
  }

  function more(): Promise<void> {
    const now = listing
    if (!hasMore.value) return Promise.resolve()
    if (now.reading && now.wanted > now.open) return now.reading
    now.wanted = now.open + 1
    return read(now, true)
  }

  function read(now: Listing, older: boolean): Promise<void> {
    if (now.reading) {
      now.readAgain = true
      return now.reading
    }
    const run = async () => {
      loading.value = true
      await readPages(now, older)
      while (now.readAgain && now === listing) {
        now.readAgain = false
        await readPages(now, false)
      }
      now.reading = null
      if (now === listing) loading.value = false
    }
    now.reading = run()
    return now.reading
  }

  // A refresh reads as many pages as were open and shows them all at once. To
  // merge a new first page with old ones would keep what was removed elsewhere.
  async function readPages(now: Listing, older: boolean) {
    const changes = now.changes
    const found = older ? [...(entries.value ?? [])] : []
    let cursor = older ? nextCursor.value : null
    let open = older ? now.open : 0
    do {
      const page = await listConversations(useHub(), cursor)
      if (now !== listing || changes !== now.changes) return
      if (!page.ok) {
        if (page.status !== 401) problem.value = problemText(page)
        return
      }
      found.push(...page.data.sessions)
      cursor = page.data.next_cursor
      open += 1
    } while (cursor !== null && open < now.wanted)
    entries.value = found
    nextCursor.value = cursor
    problem.value = null
    now.open = now.wanted = open
  }

  function rename(address: Address, title: string) {
    return change(
      () => renameConversation(useHub(), address, title),
      (stored) =>
        entries.value?.map((entry) =>
          isSame(entry, address) ? { ...entry, title: stored.title } : entry,
        ),
    )
  }

  function remove(address: Address) {
    return change(
      () => removeConversation(useHub(), address),
      () => entries.value?.filter((entry) => !isSame(entry, address)),
    )
  }

  async function change<T>(
    ask: () => Promise<Outcome<T>>,
    changed: (data: T) => ListedConversation[] | undefined,
  ): Promise<Outcome<T>> {
    const now = listing
    const done = await ask()
    if (now !== listing) return done
    if (done.ok) {
      now.changes += 1
      entries.value = changed(done.data) ?? null
    }
    // Also after a refusal: something was not as it looked.
    if (done.ok || done.status !== 401) void load()
    return done
  }

  /** `null` when the list does not have this conversation. */
  function titleOf(address: Address): string | null {
    return entries.value?.find((entry) => isSame(entry, address))?.title ?? null
  }

  return { entries, hasMore, loading, problem, load, more, rename, remove, forget, titleOf }
})

/** The conversations of two agents may have the same name. */
const isSame = (one: Address, other: Address) => pathOf(one) === pathOf(other)
