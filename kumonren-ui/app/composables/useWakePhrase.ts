import { useSessionStore } from '~/stores/session'
import { language, t } from '~/utils/i18n'
import { claimMicrophone, microphoneBusy } from '~/utils/microphoneLease'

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

interface Recognizer {
  new (): Recognition
  available?(options: { langs: string[]; processLocally: true }): Promise<string>
}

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

function localRecognizer(lang: string) {
  const { SpeechRecognition, webkitSpeechRecognition } = window as Window & {
    SpeechRecognition?: Recognizer
    webkitSpeechRecognition?: Recognizer
  }
  for (const Browser of new Set([SpeechRecognition, webkitSpeechRecognition])) {
    if (typeof Browser?.available !== 'function') continue
    try {
      const check = Browser.available.bind(Browser)
      const device = new Browser()
      if (!('processLocally' in device)) continue
      device.processLocally = true
      if (device.processLocally !== true) continue
      device.lang = lang
      device.continuous = true
      return { device, check: () => check({ langs: [lang], processLocally: true }) }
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
        if (microphoneBusy.value) return t('chat.wakeStopping')
        if (available.value) return t(ended.value ? 'chat.wakeEnded' : 'chat.wakeOff')
    }
  })

  function startTalk(fromWake = false) {
    if (microphoneBusy.value || !box.ready()) return
    woke = fromWake
    problemKey.value = null
    ended.value = false
    void box.talk()
  }

  const canListen = () => available.value && box.ready() && !document.hidden

  async function arm() {
    if (microphoneBusy.value || !canListen()) return
    const lang = language() === 'ru' ? 'ru-RU' : 'en-US'
    ended.value = false
    problemKey.value = null
    const local = localRecognizer(lang)
    if (!local) {
      problemKey.value = 'chat.wakeUnsupported'
      return
    }
    const release = claimMicrophone(local.device)
    if (!release) return
    const { device, check } = local
    const expected = wordsOnly(phrase.value, lang)
    const listeners = new AbortController()
    const options = { signal: listeners.signal }
    let requested = false
    let serviceStarted = false
    phase.value = 'starting'

    const finish = (natural = false) => {
      listeners.abort()
      cancelLocal = undefined
      const matched = phase.value === 'handoff'
      if (natural && armed.value && !matched) ended.value = true
      phase.value = 'off'
      release()
      if (matched && canListen()) startTalk(true)
    }

    cancelLocal = () => {
      if (phase.value === 'stopping') return
      const closing = phase.value === 'handoff'
      phase.value = 'stopping'
      if (!requested) finish()
      else if (!closing) device.abort()
    }

    function serviceStart() {
      serviceStarted = true
      // An early abort may have found no native service during its internal pack check.
      if (phase.value === 'stopping' || phase.value === 'handoff') device.abort()
    }

    device.addEventListener('start', serviceStart, options)
    device.addEventListener(
      'audiostart',
      () => {
        serviceStart()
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
        if (!canListen()) return disarm()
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
        const { error } = event as Event & { error: string }
        // A failed native pack check never starts the service and may not emit 'end'.
        if (error === 'language-not-supported' && !serviceStarted) {
          if (armed.value) problemKey.value = 'chat.wakeLanguage'
          finish()
          return
        }
        if (!armed.value) return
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
    device.addEventListener('end', () => finish(true), options)
    try {
      const status = await check()
      if (listeners.signal.aborted) return
      if (!canListen()) return disarm()
      if (status !== 'available') {
        problemKey.value = 'chat.wakeLanguage'
        finish()
        return
      }
      if (device.processLocally !== true) {
        problemKey.value = 'chat.wakeUnsupported'
        finish()
        return
      }
      requested = true
      device.start()
    } catch {
      if (listeners.signal.aborted) return
      problemKey.value = 'chat.wakeFailed'
      finish()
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

  return { available, armed, label, status, problem, arm, disarm, startTalk }
}
