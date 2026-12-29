import { useSessionStore } from '~/stores/session'
import { outcome, problemText, type Failure } from '~/utils/outcome'
import { t } from '../utils/i18n'
import { recordingSeconds, speechFile } from '~/utils/wav'

/**
 * Records speech and gives its text to `write`, which the person then sends
 * themselves. `page` says where the text belongs: it is read when the recording
 * starts. The recording is kept nowhere.
 */
export function useDictation<Page>(page: () => Page, write: (page: Page, text: string) => void) {
  const session = useSessionStore()
  const hub = useHub()
  const state = ref<'idle' | 'starting' | 'recording' | 'writing'>('idle')
  const failure = shallowRef<Failure | 'microphone' | 'empty' | 'recording' | null>(null)
  const problem = computed(() => {
    switch (failure.value) {
      case 'microphone':
        return t('chat.microphoneDenied')
      case 'empty':
        return t('chat.emptyRecording')
      case 'recording':
        return t('chat.recordingFailed')
      case null:
        return null
      default:
        return problemText(failure.value)
    }
  })
  /** Only a page that came over https, or from this computer, may record. */
  const possible = computed(
    () => session.dictation && !!navigator.mediaDevices && typeof MediaRecorder !== 'undefined',
  )
  let stopRecording: (() => void) | null = null
  let gone = false

  async function start() {
    if (state.value !== 'idle') return
    const [at, person] = [page(), session.person?.id]
    state.value = 'starting'
    failure.value = null
    let stream: MediaStream
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio: true })
    } catch {
      failure.value = 'microphone'
      state.value = 'idle'
      return
    }
    const release = () => stream.getTracks().forEach((track) => track.stop())
    // The page was left while the browser asked for the microphone.
    if (gone) return release()
    const parts: Blob[] = []
    const recorder = new MediaRecorder(stream)
    const limit = setTimeout(stop, recordingSeconds * 1000)
    recorder.ondataavailable = (event) => parts.push(event.data)
    recorder.onstop = () => {
      clearTimeout(limit)
      release()
      stopRecording = null
      // A recording of a page that was left, or of somebody who has signed out,
      // goes nowhere.
      if (gone || session.person?.id !== person) state.value = 'idle'
      else void send(new Blob(parts, { type: recorder.mimeType }), at, person)
    }
    stopRecording = () => recorder.stop()
    recorder.start()
    state.value = 'recording'
  }

  function stop() {
    stopRecording?.()
  }

  async function send(recording: Blob, at: Page, person: string | undefined) {
    state.value = 'writing'
    try {
      const file = await speechFile(recording)
      if (!file) {
        failure.value = 'empty'
        return
      }
      const written = await outcome(
        hub.POST('/api/v1/dictation', {
          // The document has no better type for bytes than text.
          body: file as unknown as string,
          bodySerializer: () => file,
          headers: { 'content-type': 'audio/wav' },
        }),
      )
      if (session.person?.id !== person) return
      if (written.ok) write(at, written.data.text)
      else failure.value = written
    } catch {
      failure.value = 'recording'
    } finally {
      state.value = 'idle'
    }
  }

  onBeforeUnmount(() => {
    gone = true
    stop()
  })

  return { possible, state, problem, start, stop }
}
