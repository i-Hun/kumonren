import { defineStore } from 'pinia'
import { useLiveConversation } from '~/composables/useLiveConversation'
import type { Address, Agents, ChatFile } from '~/types/chat'
import {
  answerCard,
  answerQuestion as sendAnswer,
  cancelMessage,
  changeSettings,
  pathOf,
  reorderMessages,
  sendMessage,
  stopTurn,
  uploadFile,
  type CardAnswer,
  type QuestionAnswer,
} from '~/utils/conversationApi'
import { readModelPurposes } from '~/utils/modelPurposes'
import { createOutbox } from '~/utils/outbox'
import { createRewind, type Rewind } from '~/utils/chatRewind'
import { mayRepeat, outcome, problemText, type Failure, type Outcome } from '~/utils/outcome'
import { t } from '../utils/i18n'
import { randomId } from '~/utils/randomId'
import { useConversationsStore } from '~/stores/conversations'

/** The hub has the same limit, but it may close the connection before it says so. */
const maxFileBytes = 10_000_000
const tooLarge = { ok: false, status: 413, code: 'file_too_large' } as const

type Action =
  | 'send'
  | 'attach'
  | 'stop'
  | 'approve'
  | 'deny'
  | 'answer'
  | 'cancel'
  | 'move'
  | 'settings'
  | Rewind
type Direction = 'up' | 'down'

/**
 * The open conversation. It shows only what the hub says: after an action it is
 * read again, and nothing is drawn as done before.
 */
export const useChatStore = defineStore('chat', () => {
  const { visit, actionFailure, ...live } = useLiveConversation()
  const { close, conversation, refresh } = live
  const actionProblem = computed(() => {
    const cause = actionFailure.value
    if (!cause) return null
    if (cause === 'previousFiles') return t('chat.previousFiles')
    const message = problemText(cause.failure)
    return cause.file ? `${cause.file}: ${message}` : message
  })

  let actionRevision = 0
  function clearActionProblem() {
    ++actionRevision
    actionFailure.value = null
  }
  const busy = ref<Action | null>(null)
  /** Unsent texts, by the page they were written on. */
  const drafts = ref<Record<string, string>>({})
  /** The files that go with the next message, by the conversation that keeps them. */
  const attached = ref<Record<string, ChatFile[]>>({})
  /** The name that the next new conversation gets. */
  const nextName = ref(randomId())
  const nextTeam = ref<string | null>(null)
  const teamStarts = reactive(new Map<string, string>())
  const agents = shallowRef<Agents | null>(null)
  const agentsFailure = shallowRef<Failure | null>(null)
  const agentsProblem = computed(() => agentsFailure.value && problemText(agentsFailure.value))
  /** Keep the preview over a lost reply. Only a picker selection overrides the hub. */
  const choices = reactive(new Map<string, { name: string; explicit: boolean }>())
  // Null blocks sending. Only a successful read without a preview can leave model undefined.
  const chatSetting = shallowRef<{ team: string | null; model: string | null | undefined }>()
  const settingFailure = shallowRef<Failure>()
  const settingProblem = computed(() => settingFailure.value && problemText(settingFailure.value))
  let readingSetting = 0

  async function loadChatSetting(team: string | null, headers: Record<string, string> = {}) {
    const mine = ++readingSetting
    chatSetting.value = { team, model: null }
    settingFailure.value = undefined
    const read = await readModelPurposes(useHub(), team, headers)
    if (mine !== readingSetting) return false
    if (!read.ok) {
      if (read.status !== 401) settingFailure.value = read
      return false
    }
    const chat = read.data.purposes.find((row) => row.purpose === 'chat')
    chatSetting.value = { team, model: chat?.model ?? chat?.effective_model }
    return true
  }

  function firstChoice(address: Address) {
    const chosen = choices.get(pathOf(address))
    if (chosen !== undefined) return chosen.name
    const setting = chatSetting.value
    if (setting?.team !== address.team) return undefined
    const models = agents.value?.models
    const { model = models?.length === 1 ? models[0] : undefined } = setting
    return model && model !== 'connect-a-model' ? model : undefined
  }

  /** The written agent that a new conversation chooses, by its page. */
  const writtenChoices = reactive(new Map<string, string>())
  const writtenRevision = ref(0)
  // A lost first reply can mean the hub already fixed the model at this address.
  const firstSend = reactive(new Map<string, 'uncertain' | 'other_model' | 'removed' | 'refused'>())
  let loadingAgents: Promise<Outcome<Agents>> | null = null
  const outbox = createOutbox()

  async function loadAgents() {
    if (loadingAgents) return
    agents.value = null
    agentsFailure.value = null
    const request = outcome(useHub().GET('/api/v1/agents'))
    loadingAgents = request
    const read = await request
    if (loadingAgents !== request) return
    loadingAgents = null
    if (read.ok) agents.value = read.data
    else if (read.status !== 401) agentsFailure.value = read
  }

  function conflict(path: string) {
    const state = firstSend.get(path)
    if (state !== 'uncertain') return state
    const chosen = choices.get(path)
    if (agents.value && chosen && !agents.value.models.includes(chosen.name)) return 'removed'
  }

  function nextFor(team: string) {
    const held = teamStarts.get(team)
    if (held !== undefined) return held
    const name = randomId()
    teamStarts.set(team, name)
    return name
  }

  function startNew(address: Address = { team: nextTeam.value, name: nextName.value }) {
    const path = pathOf(address)
    actionFailure.value = attached.value[path]?.length ? 'previousFiles' : null
    attached.value[path] = []
    choices.delete(path)
    writtenChoices.delete(path)
    firstSend.delete(path)
    outbox.drop(path)
    if (address.team !== null && teamStarts.get(address.team) === address.name)
      teamStarts.delete(address.team)
    else nextName.value = randomId()
  }

  /** Undefined for a new page, null while the open conversation is loading. */
  function current(address: Address) {
    const open = visit.value?.address
    if (open?.team === address.team && open.name === address.name) return conversation.value
  }

  function modelFor(address: Address): string | undefined {
    const read = current(address)
    if (read === null) return undefined
    if (read?.messages.length) {
      const fixed = read.model
      if (fixed === null || (agents.value && !agents.value.models.includes(fixed))) return undefined
      return fixed
    }
    const models = agents.value?.models
    if (!models) return undefined
    if (conflict(pathOf(address))) return undefined
    const chosen = firstChoice(address)
    return chosen !== undefined && models.includes(chosen) ? chosen : undefined
  }

  /** Another person is here, or nobody: nothing that was written may stay. */
  function forget() {
    close()
    drafts.value = {}
    attached.value = {}
    nextName.value = randomId()
    nextTeam.value = null
    teamStarts.clear()
    choices.clear()
    readingSetting++
    chatSetting.value = undefined
    settingFailure.value = undefined
    writtenChoices.clear()
    firstSend.clear()
    agents.value = null
    agentsFailure.value = null
    loadingAgents = null
    outbox.clear()
  }

  /** The hub keeps the files at once. The next message names them. */
  async function attach(address: Address, picked: File[]) {
    if (busy.value !== null) return
    const [ofPerson, now] = [attached.value, visit.value]
    for (const file of picked) {
      if (visit.value !== now) return
      const kept = await act<ChatFile>(
        'attach',
        async () => (file.size > maxFileBytes ? tooLarge : uploadFile(useHub(), address, file)),
        file.name,
      )
      // After a sign-out the rest may not go in the name of the next person.
      if (attached.value !== ofPerson) return
      if (!kept.ok) return
      reattach(address, kept.data)
    }
  }

  function reattach(address: Address, file: ChatFile) {
    detach(address, file.id)
    attached.value[pathOf(address)]!.push(file)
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
    if (!current(address) && !choices.has(path) && chatSetting.value?.team !== address.team) {
      if (!(await loadChatSetting(address.team)) || busy.value !== null) return false
    }
    const chosen = modelFor(address)
    if (chosen === undefined) return false
    // Another tab may have changed the settings since we read this conversation.
    const first = !current(address)?.messages.length
    const choice = first ? choices.get(path) : undefined
    const model = choice?.explicit ? choice.name : undefined
    if (first && !choice) choices.set(path, { name: chosen, explicit: false })
    const ids = (attached.value[path] ?? []).map(({ id }) => id)
    const written = first ? writtenChoices.get(path) : undefined
    const key = outbox.keyFor(path, JSON.stringify([model, written ?? null, text, ...ids]))
    const newChat = () =>
      address.name === nextName.value ||
      (address.team !== null && teamStarts.get(address.team) === address.name)
    const sent = await act('send', () =>
      sendMessage(useHub(), address, text, ids, model, key, written),
    )
    if (sent.ok) {
      // It is now the newest of the list, also when it was new or removed.
      void useConversationsStore().load()
      outbox.drop(path)
      choices.delete(path)
      writtenChoices.delete(path)
      firstSend.delete(path)
      attached.value[path] = []
      if (address.name === nextName.value) {
        nextName.value = randomId()
        nextTeam.value = null
      } else if (address.team !== null && teamStarts.get(address.team) === address.name) {
        teamStarts.delete(address.team)
      }
    } else if (sent.code === 'idempotency_key_reused') {
      outbox.drop(path)
    } else if (sent.status === 412 || sent.code === 'model_unavailable') {
      await loadAgents()
      if (newChat()) {
        if (sent.status === 412) firstSend.set(path, 'other_model')
        else if (firstSend.get(path) === 'uncertain') firstSend.set(path, 'removed')
        else if (agents.value?.models.includes(chosen)) firstSend.set(path, 'refused')
      }
    } else if (newChat() && mayRepeat(sent.status)) {
      firstSend.set(path, 'uncertain')
    }
    return sent.ok
  }

  /** Corrections and messages for later turns have separate queues, in history order. */
  const moves = computed(() => {
    const neighbours = new Map<number, Partial<Record<Direction, number>>>()
    const last: { next?: number; current?: number } = {}
    for (const message of conversation.value?.messages ?? []) {
      if (!message.waiting) continue
      const kind = message.correction_read === null ? 'next' : 'current'
      const above = last[kind]
      if (above !== undefined) neighbours.get(above)!.down = message.sequence
      neighbours.set(message.sequence, above === undefined ? {} : { up: above })
      last[kind] = message.sequence
    }
    return neighbours
  })

  async function move(sequence: number, direction: Direction) {
    const address = visit.value?.address
    const other = moves.value.get(sequence)?.[direction]
    if (!address || busy.value !== null || other === undefined) return
    const order = direction === 'up' ? [sequence, other] : [other, sequence]
    await act('move', () => reorderMessages(useHub(), address, order))
  }

  async function cancel(sequence: number) {
    const address = visit.value?.address
    if (!address || busy.value !== null) return
    await act('cancel', () => cancelMessage(useHub(), address, sequence))
  }

  async function changeModel(model: string) {
    const now = visit.value
    if (!now || busy.value !== null || live.liveTurn.value) return
    const done = await act('settings', () => changeSettings(useHub(), now.address, { model }))
    if (now === visit.value && !done.ok && done.code === 'model_unavailable') await loadAgents()
  }

  async function changeAgent(agent: string | null) {
    const now = visit.value
    if (!now || busy.value !== null || live.liveTurn.value) return
    const done = await act('settings', () => changeSettings(useHub(), now.address, { agent }))
    if (now === visit.value && done.ok) void useConversationsStore().load()
  }

  async function stop(turnId: string) {
    const address = visit.value?.address
    if (!address || busy.value !== null) return
    const stopped = await act('stop', () => stopTurn(useHub(), address, turnId))
    // It ended by itself meanwhile: the conversation shows how.
    if (!stopped.ok && stopped.status === 409) clearActionProblem()
  }

  async function answer(card: CardAnswer, send: typeof answerCard = answerCard) {
    const address = visit.value?.address
    if (!address || busy.value !== null) return
    await act(card.decision, () => send(useHub(), address, card))
  }

  async function answerQuestion(question: QuestionAnswer) {
    const address = visit.value?.address
    if (!address || busy.value !== null) return
    await act('answer', () => sendAnswer(useHub(), address, question))
  }

  async function act<T>(
    what: Action,
    ask: () => Promise<Outcome<T>>,
    file?: string,
  ): Promise<Outcome<T>> {
    const now = visit.value
    busy.value = what
    actionFailure.value = null
    const revision = ++actionRevision
    const done = await ask()
    if (now === visit.value) {
      if (!done.ok && revision === actionRevision) {
        actionFailure.value = { failure: done, file }
        if (done.code === 'unknown_agent') writtenRevision.value++
      }
      // Also after a refusal: something was not as it looked.
      if (done.ok || done.status !== 401) await refresh()
    }
    busy.value = null
    return done
  }

  return {
    ...live,
    visit,
    actionProblem,
    clearActionProblem,
    busy,
    drafts,
    attached,
    nextName,
    nextTeam,
    nextFor,
    agents,
    agentsProblem,
    loadAgents,
    loadChatSetting,
    settingProblem,
    firstChoice,
    choices,
    writtenChoices,
    writtenRevision,
    conflict,
    startNew,
    modelFor,
    forget,
    attach,
    detach,
    send,
    moves,
    move,
    cancel,
    changeModel,
    changeAgent,
    stop,
    ...createRewind({ visit, busy, outbox, act, conversation, reattach }),
    answer,
    answerQuestion,
  }
})
