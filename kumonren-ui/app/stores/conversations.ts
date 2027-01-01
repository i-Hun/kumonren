import { defineStore } from 'pinia'
import { useTeamProfiles } from '~/composables/useTeamProfiles'
import type { Address, ConversationPage, ListedConversation } from '~/types/chat'
import {
  branchConversation,
  pathOf,
  removeConversation,
  renameConversation,
  type BranchPoint,
} from '~/utils/conversationApi'
import { listConversations } from '~/utils/conversationReads'
import { mergedFirstPage } from '~/utils/conversationGroups'
import { mayRepeat, problemText, type Failure, type Outcome } from '~/utils/outcome'
import { createOutbox } from '~/utils/outbox'

/** One list, so a late answer for another person or team is dropped. */
interface Listing {
  team: string | null
  readable: boolean
  /** Whether the confirming recheck was unattended; null outside the one recovery attempt. */
  rechecked: boolean | null
  reading: Promise<void> | null
  readAgain: boolean
  /** The person asked for something while a reading was under way. */
  asked: boolean
  /** Pages that are shown, and that the next reading shall bring. */
  open: number
  wanted: number
  /** Titles and removals that the hub confirmed: a reading from before is old. */
  changes: number
}

const newListing = (team: string | null, readable: boolean): Listing => ({
  team,
  readable,
  rechecked: null,
  reading: null,
  readAgain: false,
  asked: false,
  open: 0,
  wanted: 1,
  changes: 0,
})

/** The conversations of the person, newest first. It shows only what the hub says. */
export const useConversationsStore = defineStore('conversations', () => {
  /** `null` until the hub has answered. */
  const entries = shallowRef<ListedConversation[] | null>(null)
  const nextCursor = ref<string | null>(null)
  /** Those with a running turn, wherever they are by time. */
  const active = shallowRef<ListedConversation[]>([])
  const loading = ref(false)
  /** Why the list may be old. */
  const failure = shallowRef<Failure | null>(null)
  const problem = computed(() => failure.value && problemText(failure.value))
  const hasMore = computed(() => nextCursor.value !== null)
  const team = ref<string | null>(null)
  let listing = newListing(null, true)
  let branches = createOutbox()

  function reset(scope: string | null, readable = true) {
    listing = newListing(scope, readable)
    entries.value = null
    active.value = []
    nextCursor.value = null
    loading.value = false
    failure.value = null
    team.value = scope
    return listing
  }

  /** Select the route's list even when its membership is not confirmed. */
  function selectScope(scope: string | null, readable: boolean) {
    if (scope !== listing.team || (!readable && listing.readable)) reset(scope, readable)
    else listing.readable = readable
  }

  /** Another person is here, or nobody. */
  function forget() {
    branches = createOutbox()
    reset(null)
  }

  /** Many calls at once lead to one more reading, and it starts after the last call. */
  function load(scope = listing.team): Promise<void> {
    if (scope !== listing.team) reset(scope)
    return read(listing, false)
  }

  /**
   * Reads the first page only, for a list that follows the work. A reading that
   * is under way does as well. A timer calls it, so it says that nobody attends
   * it: it must not keep the session of an absent person.
   */
  function refresh(scope = listing.team): Promise<void> {
    if (scope !== listing.team) reset(scope)
    const now = listing
    if (now.reading) return now.reading
    if (!entries.value) return run(now, () => readPages(now, false, true), true)
    // Forgets older pages that failed to come, so that a new call for them shows.
    now.wanted = now.open
    return run(now, () => readFirst(now), true)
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
      now.readAgain = now.asked = true
      return now.reading
    }
    const unattended = now.rechecked ?? false
    return run(now, () => readPages(now, older, unattended), unattended)
  }

  function run(now: Listing, first: () => Promise<void>, unattended: boolean): Promise<void> {
    if (!now.readable) return Promise.resolve()
    const reading = async () => {
      loading.value = true
      now.asked = false
      await first()
      while (now.readAgain && now === listing) {
        const quiet = unattended && !now.asked
        now.readAgain = now.asked = false
        await readPages(now, false, quiet)
      }
      now.reading = null
      if (now === listing) loading.value = false
    }
    now.reading = reading()
    return now.reading
  }

  function acceptPage(
    now: Listing,
    changes: number,
    page: Outcome<ConversationPage>,
    unattended: boolean,
  ): page is { ok: true; data: ConversationPage } {
    if (now !== listing) return false
    const scope = now.team
    if (scope !== null && !page.ok && page.status === 404 && page.code === 'unknown_team') {
      const retired = reset(scope, false)
      const profiles = useTeamProfiles()
      // A recheck can reopen this list once. If the endpoints still disagree,
      // wait for membership to be confirmed independently.
      if (now.rechecked !== null) profiles.revoke(scope)
      else {
        profiles.revoke(scope, {
          unattended,
          confirmed: () => {
            if (listing === retired) retired.rechecked = unattended
          },
        })
      }
      return false
    }
    if (changes !== now.changes) return false
    if (!page.ok) {
      if (page.status !== 401) failure.value = page
      return false
    }
    now.rechecked = null
    return true
  }

  // A full reading reads as many pages as were open and shows them all at once:
  // unlike a refresh it also drops what was removed elsewhere from later pages.
  async function readPages(now: Listing, older: boolean, unattended: boolean) {
    const changes = now.changes
    const found = older ? [...(entries.value ?? [])] : []
    let running = active.value
    let cursor = older ? nextCursor.value : null
    let open = older ? now.open : 0
    do {
      const page = await listConversations(useHub(), cursor, unattended, now.team)
      if (!acceptPage(now, changes, page, unattended)) return
      // A row may have gone to an older page since the one before was read.
      const known = new Set(found.map(pathOf))
      found.push(...page.data.sessions.filter((entry) => !known.has(pathOf(entry))))
      if (cursor === null) running = page.data.active
      cursor = page.data.next_cursor
      open += 1
    } while (cursor !== null && open < now.wanted)
    entries.value = found
    active.value = running
    nextCursor.value = cursor
    failure.value = null
    now.open = now.wanted = open
  }

  async function readFirst(now: Listing) {
    const changes = now.changes
    const page = await listConversations(useHub(), null, true, now.team)
    if (!acceptPage(now, changes, page, true)) return
    const { sessions, next_cursor } = page.data
    const merged = now.open > 1 ? mergedFirstPage(entries.value ?? [], sessions, next_cursor) : null
    entries.value = merged ?? sessions
    active.value = page.data.active
    if (!merged || next_cursor === null) {
      nextCursor.value = next_cursor
      // Older ones that were asked for during this reading stay wanted.
      if (now.wanted === now.open) now.wanted = 1
      now.open = 1
    }
    failure.value = null
    // An older row that ran has ended: only its own page knows how.
    const fresh = new Set([...sessions, ...page.data.active].map(pathOf))
    const ended = entries.value.some(
      (entry) =>
        (entry.state === 'waiting' || entry.state === 'working') && !fresh.has(pathOf(entry)),
    )
    if (ended) now.readAgain = true
  }

  /** The person has read this conversation, so it has no news. */
  function seen(address: Address) {
    // A reading that is under way may bring the news back.
    if (listing.reading) listing.readAgain = true
    const read = (entry: ListedConversation) =>
      entry.unread && isSame(entry, address) ? { ...entry, unread: false } : entry
    if (entries.value?.some((entry) => entry.unread && isSame(entry, address))) {
      entries.value = entries.value.map(read)
    }
    if (active.value.some((entry) => entry.unread && isSame(entry, address))) {
      active.value = active.value.map(read)
    }
  }

  /** It runs, or has an end or a question that the person has not read. */
  function hasNews(address: Address): boolean {
    return [...(entries.value ?? []), ...active.value].some(
      (entry) =>
        isSame(entry, address) &&
        (entry.unread || entry.state === 'waiting' || entry.state === 'working'),
    )
  }

  async function branch(address: Address, point: BranchPoint): Promise<Outcome<{ name: string }>> {
    const now = listing
    const outbox = branches
    const cutoff = `${pathOf(address)}#${point.from}-${point.sequence}`
    const key = outbox.keyFor(cutoff, '')
    const done = await branchConversation(useHub(), address, point, key)
    if (done.ok || !mayRepeat(done.status)) outbox.drop(cutoff, key)
    if (done.ok && now === listing) void load()
    return done
  }

  function rename(address: Address, title: string) {
    return change(
      () => renameConversation(useHub(), address, title),
      (stored) => (all) =>
        all.map((entry) => (isSame(entry, address) ? { ...entry, title: stored.title } : entry)),
    )
  }

  function remove(address: Address) {
    return change(
      () => removeConversation(useHub(), address),
      () => (all) => all.filter((entry) => !isSame(entry, address)),
    )
  }

  async function change<T>(
    ask: () => Promise<Outcome<T>>,
    changed: (data: T) => (all: ListedConversation[]) => ListedConversation[],
  ): Promise<Outcome<T>> {
    const now = listing
    const done = await ask()
    if (now !== listing) return done
    if (done.ok) {
      now.changes += 1
      const apply = changed(done.data)
      entries.value = entries.value && apply(entries.value)
      active.value = apply(active.value)
    }
    // Also after a refusal: something was not as it looked.
    if (done.ok || done.status !== 401) void load()
    return done
  }

  /** `null` when the list does not have this conversation. */
  function titleOf(address: Address): string | null {
    const all = [...(entries.value ?? []), ...active.value]
    return all.find((entry) => isSame(entry, address))?.title ?? null
  }

  return {
    team,
    entries,
    active,
    hasMore,
    loading,
    problem,
    selectScope,
    load,
    refresh,
    more,
    seen,
    hasNews,
    branch,
    rename,
    remove,
    forget,
    titleOf,
  }
})

/** The conversations of two agents may have the same name. */
const isSame = (one: Address, other: Address) => pathOf(one) === pathOf(other)
