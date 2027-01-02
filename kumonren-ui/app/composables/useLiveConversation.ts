import { useTurnSteps } from '~/composables/useTurnSteps'
import type { Address, ChatFile, Conversation, TurnEvent, Visit } from '~/types/chat'
import { listFiles, readConversation } from '~/utils/conversationReads'
import { followTurn } from '~/utils/followTurn'
import { mayRepeat, problemText, type Failure } from '~/utils/outcome'
import { isLive } from '~/utils/turnState'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'

const readAgainMs = 3000

/** Read the conversation and follow the reply for as long as the page stays open. */
export function useLiveConversation() {
  const list = useConversationsStore()
  const visit = shallowRef<Visit | null>(null)
  const conversation = shallowRef<Conversation | null>(null)
  const files = shallowRef<ChatFile[]>([])
  const turnSteps = useTurnSteps()
  const liveText = ref('')
  const connected = ref(true)
  const missing = ref(false)
  const readFailure = shallowRef<Failure | null>(null)
  const readProblem = computed(() => readFailure.value && problemText(readFailure.value))
  const actionFailure = shallowRef<
    { failure: Failure; file: string | undefined } | 'previousFiles' | null
  >(null)
  let liveRequest = ''

  const liveTurn = computed(
    () => conversation.value?.messages.find(({ turn }) => turn && isLive(turn))?.turn ?? null,
  )

  function open(address: Address) {
    close()
    visit.value = {
      address,
      reading: null,
      readAgain: false,
      timer: undefined,
      turnId: null,
      ended: false,
      unattended: false,
      leave: () => {},
    }
    return refresh()
  }

  function close() {
    visit.value?.leave()
    clearTimeout(visit.value?.timer)
    visit.value = null
    conversation.value = null
    files.value = []
    turnSteps.forget()
    liveText.value = ''
    connected.value = true
    missing.value = false
    readFailure.value = null
    actionFailure.value = null
  }

  // The list follows the work, also what began on another device or by itself.
  // A turn that is followed tells its own news.
  watch([() => list.entries, () => list.active], () => {
    const now = visit.value
    if (!now || now.reading || liveTurn.value || !list.hasNews(now.address)) return
    now.unattended = true
    void reread(now)
  })

  /** The person is here and wants to see what there is now. */
  function refresh(): Promise<void> {
    const now = visit.value
    if (!now) return Promise.resolve()
    now.unattended = false
    return reread(now)
  }

  /** Many calls at once lead to one more reading, and it starts after the last call. */
  function reread(now: Visit): Promise<void> {
    if (now.reading) {
      now.readAgain = true
      return now.reading
    }
    const read = async () => {
      do {
        now.readAgain = false
        await readOnce(now)
      } while (now.readAgain && now === visit.value)
      now.reading = null
    }
    now.reading = read()
    return now.reading
  }

  async function readOnce(now: Visit) {
    clearTimeout(now.timer)
    const read = await readConversation(useHub(), now.address, now.unattended)
    if (now !== visit.value) return
    if (read.ok) {
      list.seen(now.address)
      conversation.value = read.data
      missing.value = false
      readFailure.value = null
      follow(now)
      await Promise.all([readFiles(now), followSteps(now, read.data)])
      return
    }
    if (read.status === 401) return
    if (read.status === 404) {
      missing.value = true
      readFailure.value = null
      // What was shown is not for this person any more.
      conversation.value = null
      files.value = []
      turnSteps.forget()
      follow(now)
    } else {
      readFailure.value = read
    }
    if (mayRepeat(read.status)) readLater(now)
  }

  async function readFiles(now: Visit) {
    const read = await listFiles(useHub(), now.address, now.unattended)
    if (now !== visit.value) return
    if (read.ok) files.value = read.data.files
    else failed(now, read)
  }

  async function followSteps(now: Visit, { messages }: Conversation) {
    const turns = messages.flatMap(({ turn }) => turn ?? [])
    const failure = await turnSteps.follow(turns, now.unattended, () => now === visit.value)
    if (failure && now === visit.value) failed(now, failure)
  }

  /** The list of steps of this turn is open now. */
  function showSteps(turnId: string) {
    if (visit.value && turnSteps.want(turnId)) void reread(visit.value)
  }

  function failed(now: Visit, failure: Failure) {
    if (failure.status === 401) return
    readFailure.value = failure
    if (mayRepeat(failure.status)) readLater(now)
  }

  function readLater(now: Visit) {
    clearTimeout(now.timer)
    now.timer = setTimeout(() => void reread(now), readAgainMs)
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
      event: (event) => take(now, event),
      connected: (is) => (connected.value = is),
      ended: () => {
        now.ended = true
        connected.value = true
        void reread(now)
      },
      signedOut: () => void useSessionStore().expired(),
      unattended: () => now.unattended,
    })
  }

  function take(now: Visit, event: TurnEvent) {
    if (event.kind !== 'reply.text') return void reread(now)
    // Every request to the model begins its own text.
    const request = String((event.facts as Record<string, unknown>).request_id)
    if (request !== liveRequest) liveText.value = ''
    liveRequest = request
    liveText.value += event.text ?? ''
  }

  return {
    visit,
    conversation,
    files,
    steps: turnSteps.steps,
    showSteps,
    liveText,
    liveTurn,
    connected,
    missing,
    readProblem,
    actionFailure,
    open,
    close,
    refresh,
  }
}
