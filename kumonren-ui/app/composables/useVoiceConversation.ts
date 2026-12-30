import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import type { Address, Turn } from '~/types/chat'
import { spokenText } from '~/utils/answer'
import { notesOf } from '~/utils/disclosures'
import { openMicrophone, type Microphone } from '~/utils/microphone'
import { claimMicrophone } from '~/utils/microphoneLease'
import { failedTurnText, outcome, problemText, type Failure } from '~/utils/outcome'
import { watchPresence, type Presence } from '~/utils/presence'
import { speechFile } from '~/utils/wav'
import { t } from '../utils/i18n'

/** Each recording is paid, so noise without words may not go on for ever. */
const wordlessRecordings = 3
/**
 * Every speech that the microphone hears is sent and paid, a television too, so
 * the mode does not go on without the person. In milliseconds.
 */
const untouched = 10 * 60_000

type State =
  | 'off'
  | 'starting'
  | 'listening'
  /** The person speaks. */
  | 'hearing'
  /** The recording becomes text and the text a message. */
  | 'sending'
  /** A turn goes on. */
  | 'waiting'
  /** The answer is on its way to become sound. */
  | 'preparing'
  | 'reading'

type Cause =
  | Failure
  | { turn: string }
  | 'microphone'
  | 'recording'
  | 'wordless'
  | 'notSent'
  | 'sound'
  | 'blocked'
  | 'away'

interface Box {
  address: () => Address
  /** The written agent of the conversation is not available, so nothing may be sent. */
  blocked: () => boolean
  /** Puts words that were not sent into the message box. */
  keep: (address: Address, text: string) => void
}

/**
 * Talks with the agent of the open conversation: listens, sends what was said,
 * reads the answer aloud and listens again until `end`. Everything goes through
 * the requests of dictation, messages and spoken answers.
 */
export function useVoiceConversation({ address, blocked, keep }: Box) {
  const session = useSessionStore()
  const chat = useChatStore()
  const hub = useHub()
  const state = ref<State>('off')
  const cause = shallowRef<Cause | null>(null)
  /** Set while the conversation goes on. Of an ended one only paid words are kept. */
  let talk: {
    microphone: Microphone
    releaseCapture: () => void
    presence: Presence
    clock: ReturnType<typeof setInterval>
    wordless: number
  } | null = null
  let player: HTMLAudioElement | null = null
  /** The newest message before the words of the person, and the last turn that was dealt with. */
  let newest = 0
  let settled: string | undefined

  const possible = computed(
    () =>
      session.dictation &&
      session.speech &&
      !!navigator.mediaDevices &&
      typeof MediaRecorder !== 'undefined',
  )
  const problem = computed(() => {
    const why = cause.value
    if (why === null) return null
    if (typeof why === 'object') {
      return 'turn' in why ? failedTurnText(why.turn) : problemText(why)
    }
    return {
      microphone: () => t('chat.microphoneDenied'),
      recording: () => t('chat.recordingFailed'),
      wordless: () => t('chat.voiceWordless'),
      notSent: () => t('chat.voiceNotSent'),
      sound: () => t('chat.voiceNoSound'),
      blocked: () => t('chat.voiceBlocked'),
      away: () => t('chat.voiceAway'),
    }[why]()
  })
  /** What goes on, for the person. */
  const status = computed(() => {
    switch (state.value) {
      case 'off':
        return null
      case 'starting':
        return t('chat.voiceStarting')
      case 'listening':
        return t('chat.voiceListening')
      case 'hearing':
        return t('chat.voiceHearing')
      case 'sending':
        return t('chat.voiceSending')
      case 'preparing':
        return t('chat.voicePreparing')
      case 'reading':
        return t('chat.voiceReading')
      case 'waiting':
        return asksPerson(chat.liveTurn) ? t('chat.voiceAsks') : t('chat.voiceWaiting')
    }
  })

  const lastTurn = () => chat.conversation?.messages.findLast(({ turn }) => turn)?.turn

  /** A turn goes on or has ended that was not dealt with, whoever has begun it. */
  function unheard() {
    const last = lastTurn()
    return !!chat.liveTurn || (!!last && last.turn_id !== settled)
  }

  async function start() {
    if (state.value !== 'off') return
    const releaseCapture = claimMicrophone()
    if (!releaseCapture) return
    const person = session.person?.id
    cause.value = null
    state.value = 'starting'
    let microphone: Microphone
    try {
      microphone = await openMicrophone()
    } catch {
      releaseCapture()
      if (state.value === 'starting') end('microphone')
      return
    }
    // The page was left, or the person has ended it, while the browser asked.
    if (state.value !== 'starting' || session.person?.id !== person) {
      microphone.release()
      releaseCapture()
      return
    }
    const presence = watchPresence(untouched)
    const clock = setInterval(() => {
      if (state.value === 'listening' && presence.away()) end('away')
    }, 1000)
    talk = { microphone, releaseCapture, presence, clock, wordless: 0 }
    newest = 0
    // An answer that is already there was read by eye.
    settled = chat.liveTurn ? undefined : lastTurn()?.turn_id
    listen()
  }

  function end(why: Cause | null = null) {
    hush()
    talk?.microphone.release()
    talk?.releaseCapture()
    talk?.presence.stop()
    clearInterval(talk?.clock)
    talk = null
    cause.value = why
    state.value = 'off'
  }

  function listen() {
    if (unheard()) return follow()
    state.value = 'listening'
    hear()
  }

  /** Waits for the end of the turn, if it still goes on, to read its answer. */
  function follow() {
    hush()
    talk?.microphone.rest()
    newest = 0
    state.value = 'waiting'
  }

  function hear() {
    talk?.microphone.listen({
      reading: () => state.value === 'reading',
      began: () => {
        hush()
        state.value = 'hearing'
      },
      said: (recording, begin, finish) => void send(recording, begin, finish),
      lost: () => end('microphone'),
    })
  }

  async function send(recording: Blob, begin: number, finish: number) {
    const now = talk
    if (!now) return
    if (now.presence.away()) return end('away')
    const [to, person] = [address(), session.person?.id]
    // The words are paid and said: the person can send them by hand.
    const save = (text: string) => {
      if (session.person?.id === person) keep(to, text)
    }
    state.value = 'sending'
    let file: Blob | null
    try {
      file = await speechFile(recording, begin, finish)
    } catch {
      if (now === talk) end('recording')
      return
    }
    if (now !== talk) return
    if (!file) return listen()
    if (blocked()) return end('blocked')
    const written = await outcome(
      hub.POST('/api/v1/dictation', {
        // The document has no better type for bytes than text.
        body: file as unknown as string,
        bodySerializer: () => file,
        headers: { 'content-type': 'audio/wav' },
      }),
    )
    const text = written.ok ? written.data.text.trim() : ''
    if (now !== talk) return save(text)
    if (!written.ok) return end(written)
    if (text === '') {
      now.wordless += 1
      return now.wordless < wordlessRecordings ? listen() : end('wordless')
    }
    now.wordless = 0
    if (blocked()) {
      save(text)
      return end('blocked')
    }
    newest = Math.max(0, ...(chat.conversation?.messages ?? []).map(({ sequence }) => sequence))
    const sent = await chat.send(to, text)
    if (!sent) save(text)
    if (now !== talk) return
    if (!sent) return end('notSent')
    state.value = 'waiting'
  }

  /** Goes on when the hub has nothing more to do for what was said. */
  function settle() {
    if (state.value !== 'waiting') return
    if (chat.missing) return end()
    const messages = chat.conversation?.messages
    if (!messages || chat.liveTurn) return
    if (!messages.some(({ sequence }) => sequence > newest)) return
    if (messages.some(({ waiting }) => waiting)) return
    const turn = lastTurn()
    if (!turn || turn.turn_id === settled) return listen()
    settled = turn.turn_id
    if (turn.state === 'failed') return end({ turn: turn.code })
    if (turn.state === 'done') return void read(turn)
    listen()
  }

  async function read(turn: Extract<Turn, { state: 'done' }>) {
    const now = talk
    const text = spokenText(turn.presentation?.original ?? turn.answer, notesOf(turn))
    if (text.trim() === '') return listen()
    state.value = 'preparing'
    const made = await outcome(hub.POST('/api/v1/speech', { body: { text }, parseAs: 'blob' }))
    // Another turn may have ended meanwhile, and its answer be the one in preparation.
    if (now !== talk || state.value !== 'preparing' || settled !== turn.turn_id) return
    if (!made.ok) return end(made)
    const sound = new Audio(URL.createObjectURL(made.data as unknown as Blob))
    player = sound
    const over = (next: () => void) => () => {
      if (player !== sound) return
      hush()
      next()
    }
    // The microphone is open already: it goes on with the same recording.
    sound.onended = over(() => (state.value = 'listening'))
    const failed = over(() => end('sound'))
    sound.onerror = failed
    state.value = 'reading'
    hear()
    sound.play().catch(failed)
  }

  /** Ends the reading. */
  function hush() {
    if (!player) return
    const sound = player
    player = null
    sound.pause()
    URL.revokeObjectURL(sound.src)
  }

  watch([state, () => chat.conversation, () => chat.missing], settle)
  // The person has written a message meanwhile, or a turn has begun by itself.
  // It may have ended before the conversation was read again.
  watch(
    () => chat.conversation,
    () => {
      if (['listening', 'preparing', 'reading'].includes(state.value) && unheard()) follow()
    },
  )
  // An undone turn has no answer to read any more.
  watch(
    () => chat.conversation,
    () => {
      if (state.value !== 'preparing' && state.value !== 'reading') return
      const gone = chat.conversation?.messages.some(
        ({ undone, turn }) => undone && turn?.turn_id === settled,
      )
      if (!gone) return
      hush()
      if (state.value === 'preparing') hear()
      state.value = 'listening'
    },
  )
  watch(
    () => session.person?.id,
    () => end(),
  )
  onBeforeUnmount(() => end())

  return { possible, state, status, problem, start, end: () => end() }
}

/** The turn goes on only after an approval, an answer or a look of the person. */
function asksPerson(turn: Turn | null): boolean {
  return turn?.state === 'waiting' && !!(turn.approval || turn.question || turn.stall)
}
