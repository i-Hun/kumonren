import { useSessionStore } from '~/stores/session'
import { outcome, problemText } from '~/utils/outcome'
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
  const problem = ref<string | null>(null)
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
    problem.value = null
    let stream: MediaStream
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio: true })
    } catch {
      problem.value = 'The browser gave no microphone. Allow it for this page and try again.'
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
        problem.value = 'Nothing was recorded.'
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
      else problem.value = problemText(written)
    } catch {
      problem.value = 'The browser could not read the recording.'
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
