import { useSessionStore } from '~/stores/session'
import { language, t } from '~/utils/i18n'

type Phase = 'off' | 'starting' | 'listening' | 'checking' | 'handoff' | 'stopping'
type Problem =
  'chat.wakeUnsupported' | 'chat.wakePermission' | 'chat.wakeLanguage' | 'chat.wakeFailed'

interface Recognition extends EventTarget {
  processLocally?: boolean
  lang: string
  continuous: boolean
  start(): void
  abort(): void
}

type Recognizer = new () => Recognition

interface RecognitionResult extends Event {
  resultIndex: number
  results: ArrayLike<{ isFinal: boolean; 0: { transcript: string } }>
}

interface VoiceBox {
  available: () => boolean
  ready: () => boolean
  page: () => string
  talking: () => boolean
  talk: () => Promise<void>
  endTalk: () => void
}

// A composer can unmount before the browser finishes closing recognition or
// answering a microphone prompt. The next composer must not open another capture yet.
const microphonePending = ref(false)

function localRecognizer(lang: string): Recognition | undefined {
  const { SpeechRecognition, webkitSpeechRecognition } = window as Window & {
    SpeechRecognition?: Recognizer
    webkitSpeechRecognition?: Recognizer
  }
  for (const Browser of new Set([SpeechRecognition, webkitSpeechRecognition])) {
    if (!Browser) continue
    try {
      const device = new Browser()
      if (!('processLocally' in device)) continue
      device.processLocally = true
      if (device.processLocally !== true) continue
      device.lang = lang
      device.continuous = true
      return device
    } catch {
      // An unusable constructor or local setting is not a reason to allow remote recognition.
    }
  }
}

function wordsOnly(text: string, lang: string): string {
  return text
    .normalize('NFKC')
    .toLocaleLowerCase(lang)
    .replace(/[\p{P}\s]+/gu, ' ')
    .trim()
}

export function useWakePhrase(box: VoiceBox) {
  const session = useSessionStore()
  const route = useRouter().currentRoute
  const phase = ref<Phase>('off')
  const problemKey = ref<Problem | null>(null)
  const ended = ref(false)
  let cancelLocal: (() => void) | undefined
  let woke = false

  const available = computed(() => !!session.person?.id && box.available())
  const phrase = computed(() => t('chat.wakePhrase'))
  const label = computed(() => t('chat.wakeArm', { phrase: phrase.value }))
  const problem = computed(() => problemKey.value && t(problemKey.value))
  const armed = computed(() => phase.value !== 'off' && phase.value !== 'stopping')
  const status = computed(() => {
    switch (phase.value) {
      case 'starting':
        return t('chat.wakeStarting')
      case 'listening':
        return t('chat.wakeListening', { phrase: phrase.value })
      case 'checking':
        return t('chat.wakeChecking')
      case 'handoff':
        return t('chat.wakeHandoff')
      case 'stopping':
        return t('chat.wakeStopping')
      case 'off':
        if (microphonePending.value) return t('chat.wakeStopping')
        if (available.value) return t(ended.value ? 'chat.wakeEnded' : 'chat.wakeOff')
    }
  })

  async function startTalk(fromWake = false) {
    if (microphonePending.value || !box.ready()) return
    woke = fromWake
    problemKey.value = null
    ended.value = false
    microphonePending.value = true
    try {
      await box.talk()
    } finally {
      microphonePending.value = false
    }
  }

  function arm() {
    if (microphonePending.value || !available.value || !box.ready() || document.hidden) return
    const lang = language() === 'ru' ? 'ru-RU' : 'en-US'
    ended.value = false
    problemKey.value = null
    const device = localRecognizer(lang)
    if (!device) {
      problemKey.value = 'chat.wakeUnsupported'
      return
    }
    const expected = wordsOnly(phrase.value, lang)
    const listeners = new AbortController()
    const options = { signal: listeners.signal }
    microphonePending.value = true
    phase.value = 'starting'

    function finish() {
      listeners.abort()
      cancelLocal = undefined
      const matched = phase.value === 'handoff'
      if (armed.value && !matched) ended.value = true
      phase.value = 'off'
      microphonePending.value = false
      if (matched && available.value && !document.hidden) void startTalk(true)
    }

    cancelLocal = () => {
      if (phase.value === 'stopping') return
      const closing = phase.value === 'handoff'
      phase.value = 'stopping'
      if (!closing) device.abort()
    }

    // 'start' only indicates that the recognition service started. 'audiostart'
    // and 'audioend' describe the browser's microphone capture.
    device.addEventListener(
      'audiostart',
      () => {
        if (phase.value === 'starting' || phase.value === 'checking') phase.value = 'listening'
      },
      options,
    )
    device.addEventListener(
      'audioend',
      () => {
        if (phase.value === 'listening') phase.value = 'checking'
      },
      options,
    )
    device.addEventListener(
      'result',
      (event) => {
        if (phase.value !== 'listening' && phase.value !== 'checking') return
        if (document.hidden || !available.value || !box.ready()) return disarm()
        const { resultIndex, results } = event as RecognitionResult
        for (let i = resultIndex; i < results.length; i++) {
          const result = results[i]!
          if (!result.isFinal || wordsOnly(result[0].transcript, lang) !== expected) continue
          phase.value = 'handoff'
          device.abort()
          return
        }
      },
      options,
    )
    device.addEventListener(
      'error',
      (event) => {
        if (!armed.value) return
        const { error } = event as Event & { error: string }
        // An abort after a match is expected; a different error cancels the handoff.
        if (phase.value === 'handoff' && error === 'aborted') return
        if (error === 'no-speech') ended.value = true
        else if (error === 'language-not-supported') problemKey.value = 'chat.wakeLanguage'
        else if (error === 'not-allowed' || error === 'service-not-allowed')
          problemKey.value = 'chat.wakePermission'
        else problemKey.value = 'chat.wakeFailed'
        disarm()
      },
      options,
    )
    // Do not acquire the conversation microphone until native recognition has ended.
    device.addEventListener('end', finish, options)
    try {
      device.start()
    } catch {
      finish()
      ended.value = false
      problemKey.value = 'chat.wakeFailed'
    }
  }

  function disarm() {
    cancelLocal?.()
  }

  function reset() {
    disarm()
    if (woke) box.endTalk()
    problemKey.value = null
    ended.value = false
  }

  function visibilityChanged() {
    if (document.hidden) reset()
  }

  watch(
    box.talking,
    (on) => {
      if (!on) woke = false
    },
    { flush: 'sync' },
  )
  watch(
    box.ready,
    (ready) => {
      if (!ready) disarm()
    },
    { flush: 'sync' },
  )
  watch(
    [box.page, () => route.value.fullPath, available, () => session.person?.id, language],
    reset,
    {
      flush: 'sync',
    },
  )
  onMounted(() => {
    document.addEventListener('visibilitychange', visibilityChanged)
    window.addEventListener('pagehide', reset)
  })
  onBeforeUnmount(() => {
    reset()
    document.removeEventListener('visibilitychange', visibilityChanged)
    window.removeEventListener('pagehide', reset)
  })

  return { available, armed, microphonePending, label, status, problem, arm, disarm, startTalk }
}
