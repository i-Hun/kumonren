import { defineStore } from 'pinia'
import type { Address, Agents, ChatFile, Conversation, TurnEvent } from '~/types/chat'
import {
  answerCard,
  answerQuestion as sendAnswer,
  listFiles,
  pathOf,
  readConversation,
  sendMessage,
  stopTurn,
  uploadFile,
  type CardAnswer,
  type QuestionAnswer,
} from '~/utils/conversationApi'
import { followTurn } from '~/utils/followTurn'
import { createOutbox } from '~/utils/outbox'
import { mayRepeat, outcome, problemText, type Outcome } from '~/utils/outcome'
import { randomId } from '~/utils/randomId'
import { isLive } from '~/utils/turnState'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'

const readAgainMs = 3000

/** The hub has the same limit, but it may close the connection before it says so. */
const maxFileBytes = 10_000_000
const tooLarge = { ok: false, status: 413, code: 'file_too_large' } as const

type Action = 'send' | 'attach' | 'stop' | 'approve' | 'deny' | 'answer'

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
  /** All files of the open conversation. */
  const files = shallowRef<ChatFile[]>([])
  /** The text of the reply that is being written. */
  const liveText = ref('')
  const connected = ref(true)
  const missing = ref(false)
  /** Why the conversation shown may be old, and why the last action was not done. */
  const readProblem = ref<string | null>(null)
  const actionProblem = ref<string | null>(null)
  const busy = ref<Action | null>(null)
  /** Unsent texts, by the page they were written on. */
  const drafts = ref<Record<string, string>>({})
  /** The files that go with the next message, by the conversation that keeps them. */
  const attached = ref<Record<string, ChatFile[]>>({})
  /** The name that the next new conversation gets. */
  const nextName = ref(randomId())
  /** The team whose agent gets it. Its words and files are kept too. */
  const nextTeam = ref<string | null>(null)
  const agents = shallowRef<Agents | null>(null)
  const agentsProblem = ref<string | null>(null)
  /** Until the hub fixes a model, keep the choice with its draft, also over a lost reply. */
  const choices = reactive(new Map<string, string>())
  // A lost first reply can mean the hub already fixed the model at this address.
  const firstSend = reactive(new Map<string, 'uncertain' | 'other_model' | 'removed' | 'refused'>())
  let loadingAgents: Promise<Outcome<Agents>> | null = null
  const outbox = createOutbox()
  let visit: Visit | null = null
  let liveRequest = ''

  const liveTurn = computed(
    () => conversation.value?.messages.find(({ turn }) => turn && isLive(turn))?.turn ?? null,
  )

  async function loadAgents() {
    if (loadingAgents) return
    agents.value = null
    agentsProblem.value = null
    const request = outcome(useHub().GET('/api/v1/agents'))
    loadingAgents = request
    const read = await request
    if (loadingAgents !== request) return
    loadingAgents = null
    if (read.ok) agents.value = read.data
    else if (read.status !== 401) agentsProblem.value = problemText(read)
  }

  function conflict(path: string) {
    const state = firstSend.get(path)
    if (state !== 'uncertain') return state
    const chosen = choices.get(path)
    if (agents.value && chosen && !agents.value.models.includes(chosen)) return 'removed'
  }

  function startNew() {
    const path = pathOf({ team: nextTeam.value, name: nextName.value })
    actionProblem.value = attached.value[path]?.length
      ? 'Files belong to the previous conversation. Attach the files again before sending.'
      : null
    attached.value[path] = []
    choices.delete(path)
    firstSend.delete(path)
    outbox.drop(path)
    nextName.value = randomId()
  }

  function modelFor(address: Address): string | undefined {
    if (visit && visit.address.team === address.team && visit.address.name === address.name) {
      if (!conversation.value) return undefined
      const fixed = conversation.value.model
      if (fixed !== null)
        return agents.value && !agents.value.models.includes(fixed) ? undefined : fixed
      if (conversation.value.messages.length > 0) return undefined
    }
    const models = agents.value?.models
    if (!models) return undefined
    const path = pathOf(address)
    if (conflict(path)) return undefined
    const chosen = choices.get(path)
    if (chosen !== undefined) return models.includes(chosen) ? chosen : undefined
    return models.length === 1 ? models[0] : undefined
  }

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
    files.value = []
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
    attached.value = {}
    nextName.value = randomId()
    nextTeam.value = null
    choices.clear()
    firstSend.clear()
    agents.value = null
    agentsProblem.value = null
    loadingAgents = null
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
      useConversationsStore().seen(now.address)
      conversation.value = read.data
      missing.value = false
      readProblem.value = null
      follow(now)
      await readFiles(now)
      return
    }
    if (read.status === 401) return
    if (read.status === 404) {
      missing.value = true
      readProblem.value = null
      // What was shown is not for this person any more.
      conversation.value = null
      files.value = []
      follow(now)
    } else {
      readProblem.value = problemText(read)
    }
    if (mayRepeat(read.status)) readLater(now)
  }

  async function readFiles(now: Visit) {
    const read = await listFiles(useHub(), now.address)
    if (now !== visit) return
    if (read.ok) files.value = read.data.files
    else if (read.status !== 401) {
      readProblem.value = problemText(read)
      if (mayRepeat(read.status)) readLater(now)
    }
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

  /** The hub keeps the files at once. The next message names them. */
  async function attach(address: Address, picked: File[]) {
    if (busy.value !== null) return
    const path = pathOf(address)
    const [ofPerson, now] = [attached.value, visit]
    for (const file of picked) {
      if (visit !== now) return
      const kept = await act<ChatFile>('attach', async () =>
        file.size > maxFileBytes ? tooLarge : uploadFile(useHub(), address, file),
      )
      // After a sign-out the rest may not go in the name of the next person.
      if (attached.value !== ofPerson) return
      if (!kept.ok) {
        // The files after it were not sent either.
        if (actionProblem.value) actionProblem.value = `${file.name}: ${actionProblem.value}`
        return
      }
      detach(address, kept.data.id)
      attached.value[path] = [...(attached.value[path] ?? []), kept.data]
    }
  }

  /** The next message goes without this file. */
  function detach(address: Address, id: string) {
    const path = pathOf(address)
    attached.value[path] = (attached.value[path] ?? []).filter((file) => file.id !== id)
  }

  /** `true` when the hub has stored the message. The text stays until then. */
  async function send(address: Address, text: string): Promise<boolean> {
    if (busy.value !== null) return false
    const path = pathOf(address)
    const model = modelFor(address)
    if (model === undefined) return false
    choices.set(path, model)
    const ids = (attached.value[path] ?? []).map(({ id }) => id)
    const key = outbox.keyFor(path, JSON.stringify([model, text, ...ids]))
    const sent = await act('send', () => sendMessage(useHub(), address, text, ids, model, key))
    if (sent.ok) {
      // It is now the newest of the list, also when it was new or removed.
      void useConversationsStore().load()
      outbox.drop(path)
      choices.delete(path)
      firstSend.delete(path)
      attached.value[path] = []
      if (address.name === nextName.value) {
        nextName.value = randomId()
        nextTeam.value = null
      }
    } else if (sent.code === 'idempotency_key_reused') {
      outbox.drop(path)
    } else if (sent.status === 412 || sent.code === 'model_unavailable') {
      await loadAgents()
      if (address.name === nextName.value) {
        if (sent.status === 412) firstSend.set(path, 'other_model')
        else if (firstSend.get(path) === 'uncertain') firstSend.set(path, 'removed')
        else if (agents.value?.models.includes(model)) firstSend.set(path, 'refused')
      }
    } else if (address.name === nextName.value && mayRepeat(sent.status)) {
      firstSend.set(path, 'uncertain')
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

  async function act<T>(what: Action, ask: () => Promise<Outcome<T>>): Promise<Outcome<T>> {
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
    files,
    liveText,
    liveTurn,
    connected,
    missing,
    readProblem,
    actionProblem,
    busy,
    drafts,
    attached,
    nextName,
    nextTeam,
    agents,
    agentsProblem,
    loadAgents,
    choices,
    conflict,
    startNew,
    modelFor,
    open,
    close,
    forget,
    refresh,
    attach,
    detach,
    send,
    stop,
    answer,
    answerQuestion,
  }
})
