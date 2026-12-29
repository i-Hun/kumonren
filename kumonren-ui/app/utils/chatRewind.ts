import type { Address, ChatFile } from '~/types/chat'
import { useConversationsStore } from '~/stores/conversations'
import { compactConversation, pathOf, retryExchange, undoExchange } from './conversationApi'
import type { createOutbox } from './outbox'
import { mayRepeat, type Outcome } from './outcome'

export type Rewind = 'undo' | 'retry' | 'compact'

interface Chat {
  visit: Readonly<{ value: { address: Address } | null | undefined }>
  busy: Readonly<{ value: unknown }>
  outbox: ReturnType<typeof createOutbox>
  act: <T>(what: Rewind, ask: () => Promise<Outcome<T>>) => Promise<Outcome<T>>
  conversation: Readonly<{ value: { messages: unknown[] } | null }>
  /** Puts a file that the hub keeps to the next message. */
  reattach: (address: Address, file: ChatFile) => void
}

/** What the open conversation can take back or summarise. */
export function createRewind({ visit, busy, outbox, act, conversation, reattach }: Chat) {
  const open = () => (busy.value === null ? visit.value?.address : undefined)

  /**
   * A lost reply keeps the key, so a repeat does not take a second exchange
   * back. A newer message makes it another command.
   */
  async function keyed<T>(
    what: Rewind,
    address: Address,
    ask: (key: string) => Promise<Outcome<T>>,
  ): Promise<Outcome<T>> {
    const slot = `${what} ${pathOf(address)} ${conversation.value?.messages.length}`
    const key = outbox.keyFor(slot, what)
    const done = await act(what, () => ask(key))
    if (done.ok || !mayRepeat(done.status)) outbox.drop(slot)
    if (done.ok) void useConversationsStore().load()
    return done
  }

  return {
    /** The text that was taken back, to edit and send again. Its files wait beside it. */
    async undo(): Promise<string | undefined> {
      const address = open()
      if (!address) return
      const done = await keyed('undo', address, (key) => undoExchange(useHub(), address, key))
      if (!done.ok) return
      for (const file of done.data.files) reattach(address, file)
      return done.data.text
    },
    async retry(): Promise<boolean> {
      const address = open()
      if (!address) return false
      const done = await keyed('retry', address, (key) => retryExchange(useHub(), address, key))
      return done.ok
    },
    async compact(): Promise<boolean> {
      const address = open()
      if (!address) return false
      const done = await act('compact', () => compactConversation(useHub(), address))
      return done.ok
    },
  }
}
