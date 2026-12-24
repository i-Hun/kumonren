import { defineStore } from 'pinia'
import type { Address, Conversation, TurnEvent } from '~/types/chat'
import {
  answerCard,
  answerQuestion as sendAnswer,
  pathOf,
  readConversation,
  sendMessage,
  stopTurn,
  type CardAnswer,
  type QuestionAnswer,
} from '~/utils/conversationApi'
import { followTurn } from '~/utils/followTurn'
import { createOutbox } from '~/utils/outbox'
import { mayRepeat, problemText, type Outcome } from '~/utils/outcome'
import { randomId } from '~/utils/randomId'
import { isLive } from '~/utils/turnState'
import { useSessionStore } from '~/stores/session'

const readAgainMs = 3000

/** What belongs to one opened conversation, so that a late answer to another is dropped. */
interface Visit {
  address: Address
  reading: Promise<void> | null
  readAgain: boolean
  timer: ReturnType<typeof setTimeout> | undefined
  /** The turn whose events are read, also after they ended. */
  turnId: string | null
  ended: boolean
  leave: () => void
}

/**
 * The open conversation. It shows only what the hub says: after an action it is
 * read again, and nothing is drawn as done before.
 */
export const useChatStore = defineStore('chat', () => {
  const conversation = shallowRef<Conversation | null>(null)
  /** The text of the reply that is being written. */
  const liveText = ref('')
  const connected = ref(true)
  const missing = ref(false)
  /** Why the conversation shown may be old, and why the last action was not done. */
  const readProblem = ref<string | null>(null)
  const actionProblem = ref<string | null>(null)
  const busy = ref<'send' | 'stop' | 'approve' | 'deny' | 'answer' | null>(null)
  /** Unsent texts, by the page they were written on. */
  const drafts = ref<Record<string, string>>({})
  /** The name that the next new conversation gets. */
  const nextName = ref(randomId())
  const outbox = createOutbox()
  let visit: Visit | null = null
  let liveRequest = ''

  const liveTurn = computed(
    () => conversation.value?.messages.find(({ turn }) => turn && isLive(turn))?.turn ?? null,
  )

  function open(address: Address) {
    close()
    visit = {
      address,
      reading: null,
      readAgain: false,
      timer: undefined,
      turnId: null,
      ended: false,
      leave: () => {},
    }
    return refresh()
  }

  function close() {
    visit?.leave()
    clearTimeout(visit?.timer)
    visit = null
    conversation.value = null
    liveText.value = ''
    connected.value = true
    missing.value = false
    readProblem.value = null
    actionProblem.value = null
  }

  /** Another person is here, or nobody: nothing that was written may stay. */
  function forget() {
    close()
    drafts.value = {}
    nextName.value = randomId()
    outbox.clear()
  }

  /** Many calls at once lead to one more reading, and it starts after the last call. */
  function refresh(): Promise<void> {
    const now = visit
    if (!now) return Promise.resolve()
    if (now.reading) {
      now.readAgain = true
      return now.reading
    }
    const read = async () => {
      do {
        now.readAgain = false
        await readOnce(now)
      } while (now.readAgain && now === visit)
      now.reading = null
    }
    now.reading = read()
    return now.reading
  }

  async function readOnce(now: Visit) {
    clearTimeout(now.timer)
    const read = await readConversation(useHub(), now.address)
    if (now !== visit) return
    if (read.ok) {
      conversation.value = read.data
      missing.value = false
      readProblem.value = null
      follow(now)
      return
    }
    if (read.status === 401) return
    if (read.status === 404) {
      missing.value = true
      readProblem.value = null
      // What was shown is not for this person any more.
      conversation.value = null
      follow(now)
    } else {
      readProblem.value = problemText(read)
    }
    if (mayRepeat(read.status)) readLater(now)
  }

  function readLater(now: Visit) {
    clearTimeout(now.timer)
    now.timer = setTimeout(() => void refresh(), readAgainMs)
  }

  function follow(now: Visit) {
    const turnId = liveTurn.value?.turn_id ?? null
    if (turnId === now.turnId) {
      // Its events are over, but the conversation did not say so yet.
      if (turnId !== null && now.ended) readLater(now)
      return
    }
    now.leave()
    now.leave = () => {}
    now.turnId = turnId
    now.ended = false
    liveText.value = ''
    liveRequest = ''
    connected.value = true
    if (turnId === null) return
    now.leave = followTurn(turnId, {
      event: take,
      connected: (is) => (connected.value = is),
      ended: () => {
        now.ended = true
        connected.value = true
        void refresh()
      },
      signedOut: () => void useSessionStore().expired(),
    })
  }

  function take(event: TurnEvent) {
    if (event.kind !== 'reply.text') return void refresh()
    // Every request to the model begins its own text.
    const request = String((event.facts as Record<string, unknown>).request_id)
    if (request !== liveRequest) liveText.value = ''
    liveRequest = request
    liveText.value += event.text ?? ''
  }

  /** `true` when the hub has stored the message. The text stays until then. */
  async function send(address: Address, text: string): Promise<boolean> {
    if (busy.value !== null) return false
    const path = pathOf(address)
    const sent = await act('send', () =>
      sendMessage(useHub(), address, text, outbox.keyFor(path, text)),
    )
    if (sent.ok) {
      outbox.drop(path)
      if (address.name === nextName.value) nextName.value = randomId()
    } else if (sent.code === 'idempotency_key_reused') {
      outbox.drop(path)
    }
    return sent.ok
  }

  async function stop(turnId: string) {
    const address = visit?.address
    if (!address || busy.value !== null) return
    const stopped = await act('stop', () => stopTurn(useHub(), address, turnId))
    // It ended by itself meanwhile: the conversation shows how.
    if (!stopped.ok && stopped.status === 409) actionProblem.value = null
  }

  async function answer(card: CardAnswer) {
    const address = visit?.address
    if (!address || busy.value !== null) return
    await act(card.decision, () => answerCard(useHub(), address, card))
  }

  async function answerQuestion(question: QuestionAnswer) {
    const address = visit?.address
    if (!address || busy.value !== null) return
    await act('answer', () => sendAnswer(useHub(), address, question))
  }

  async function act(
    what: 'send' | 'stop' | 'approve' | 'deny' | 'answer',
    ask: () => Promise<Outcome<unknown>>,
  ): Promise<Outcome<unknown>> {
    const now = visit
    busy.value = what
    actionProblem.value = null
    const done = await ask()
    if (now === visit) {
      if (!done.ok) actionProblem.value = problemText(done)
      // Also after a refusal: something was not as it looked.
      if (done.ok || done.status !== 401) await refresh()
    }
    busy.value = null
    return done
  }

  return {
    conversation,
    liveText,
    liveTurn,
    connected,
    missing,
    readProblem,
    actionProblem,
    busy,
    drafts,
    nextName,
    open,
    close,
    forget,
    refresh,
    send,
    stop,
    answer,
    answerQuestion,
  }
})
