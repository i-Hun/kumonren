import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, beforeEach, expect, vi } from 'vitest'
import MessageBox from '~/components/MessageBox.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import type { Turn } from '~/types/chat'
import { conversation, done, hubStandIn, json, openStream, turn } from './hubStandIn'

const agents = json({
  model: 'm-1',
  models: ['m-1'],
  profile: 'guided',
  teams: [],
  mattermost: false,
  company_sign_in: false,
})
const mp3 = () => new Response('sound', { headers: { 'content-type': 'audio/mpeg' } })
export const words = json({ text: ' the weeks ' })
export const address = { team: null, name: 'one' }
export const [say, dictate, speak] = [
  '/api/v1/sessions/one/messages',
  '/api/v1/dictation',
  '/api/v1/speech',
]

/** The sound at the microphone, from 0 to 1. */
let level = 0
/** Where each recording was cut, in seconds, and how long it became. */
export const cuts: { from: number; seconds: number }[] = []
/** Recorders that began and audio contexts that were closed. */
export const counts = { recorders: 0, closed: 0 }
export const tracks: { enabled: boolean; stop: () => void; onended: (() => void) | null }[] = []
/** The page that the test has not left yet. */
let mounted: { unmount: () => void } | undefined
export const players: {
  src: string
  paused: boolean
  onended?: () => void
  onerror?: () => void
}[] = []

/** `broken`: it gives the microphone, but no way to hear its level. */
export function browser(refuses = false, broken = false) {
  vi.stubGlobal('navigator', {
    mediaDevices: {
      getUserMedia: async () => {
        if (refuses) throw new Error('no')
        const track = { enabled: true, stop: vi.fn(), onended: null }
        tracks.push(track)
        return { getTracks: () => [track] }
      },
    },
  })
  vi.stubGlobal(
    'MediaRecorder',
    class {
      mimeType = 'audio/webm'
      ondataavailable: (event: { data: Blob }) => void = () => {}
      onstop: () => void = () => {}
      start() {
        counts.recorders += 1
      }
      stop() {
        this.ondataavailable({ data: new Blob(['sound']) })
        this.onstop()
      }
    },
  )
  vi.stubGlobal(
    'AudioContext',
    class {
      createAnalyser = () => ({
        fftSize: 16,
        getFloatTimeDomainData: (samples: Float32Array) => samples.fill(level),
      })
      createMediaStreamSource = () => {
        if (broken) throw new Error('broken')
        return { connect() {} }
      }
      decodeAudioData = async () => ({ duration: 1000 })
      close = async () => void (counts.closed += 1)
    },
  )
  vi.stubGlobal(
    'OfflineAudioContext',
    class {
      constructor(_: number, length: number, rate: number) {
        cuts.push({ from: 0, seconds: length / rate })
      }
      destination = null
      createBufferSource = () => ({
        connect() {},
        start: (_: number, from: number) => (cuts.at(-1)!.from = from),
      })
      startRendering = async () => ({ getChannelData: () => new Float32Array(16) })
    },
  )
  vi.stubGlobal(
    'Audio',
    class {
      paused = true
      constructor(public src: string) {
        players.push(this)
      }
      play = async () => void (this.paused = false)
      pause = () => (this.paused = true)
    },
  )
  // The sound of the test is no blob of its browser.
  vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:sound')
  vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => {})
}

type Reply = () => Response | Promise<Response>

interface Answers {
  dictation?: Reply[]
  speech?: Reply[]
  sent?: Reply
  /** The written agent of the conversation, and what the hub says of those that there are. */
  agent?: string
  cards?: Reply[]
  /** The turn that a message begins; none: the last one of `turns`. */
  begins?: Turn
  /** More routes of the hub. */
  routes?: Record<string, Reply[]>
}

/** The box of a conversation that has one answer. A message begins the turn `t2`. */
export async function talk(answers: Answers = {}, first: Turn = done('old', { turn_id: 't0' })) {
  let turns = [first]
  let undone = -1
  const hub = hubStandIn({
    'GET /api/v1/agents': [agents],
    'GET /api/v1/sessions': [json({ sessions: [], active: [], next_cursor: null })],
    'GET /api/v1/sessions/one': [
      () => {
        const read = conversation(...turns)
        const gone = read.messages[undone]
        if (gone) gone.undone = true
        return json({ ...read, agent: answers.agent ?? null })()
      },
    ],
    'GET /api/v1/written-agents': answers.cards ?? [json({ agents: [] })],
    'GET /api/v1/turns/t1/events': [openStream().answer],
    'GET /api/v1/turns/t2/events': [openStream().answer],
    [`POST ${say}`]: [
      () => {
        if (answers.sent) return answers.sent()
        turns = [...turns, answers.begins ?? turn({ turn_id: 't2' })]
        return json({})()
      },
    ],
    [`POST ${dictate}`]: answers.dictation ?? [words],
    [`POST ${speak}`]: answers.speech ?? [mp3],
    ...answers.routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  session.person = { id: 'ada', name: 'Ada' }
  session.dictation = session.speech = true
  session.formKey = 'key'
  const chat = useChatStore()
  await chat.open(address)
  const props = { address, placeholder: 'Write' }
  const page = await mountSuspended(MessageBox, { props })
  mounted = page
  await flushPromises()
  const button = (name: string) => page.find(`button[aria-label="${name}"]`)
  const press = async (name: string) => {
    await button(name).trigger('click')
    await flushPromises()
  }
  const status = () => page.find('[aria-live]').text()
  const shows = (text: string) => vi.waitFor(() => expect(status()).toContain(text))
  /** The hub changes the newest turn. */
  const becomes = async (next: Turn) => {
    turns = [...turns.slice(0, -1), next]
    await chat.refresh()
    await flushPromises()
  }
  /** The hub has a turn more. */
  const begins = async (next: Turn) => {
    turns = [...turns, next]
    await chat.refresh()
    await flushPromises()
  }
  const box = () => page.find('textarea').element.value
  /** The words of the notes, once the microphone is given back. */
  const ended = async () => {
    await vi.waitFor(() => expect(button(start).exists()).toBe(true))
    for (const track of tracks) expect(track.stop).toHaveBeenCalled()
    return page
      .findAll('[role=alert]')
      .map((note) => note.text())
      .join(' ')
  }
  /** The hub takes the newest turn back. */
  const undo = async () => {
    undone = turns.length - 1
    await chat.refresh()
    await flushPromises()
  }
  return { hub, chat, page, button, press, status, shows, becomes, begins, undo, box, ended }
}

export async function sound(loud: number, ms: number) {
  level = loud
  vi.advanceTimersByTime(ms)
  await flushPromises()
}
/** An answer that comes when the test says so. */
export function later() {
  let give: (answer: Response) => void = () => {}
  const reply = () => new Promise<Response>((resolve) => (give = resolve))
  const answer = async (response: Response) => {
    give(response)
    await flushPromises()
    // The answer is read in more than one step.
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  return { reply, answer }
}
export function leave() {
  mounted?.unmount()
  mounted = undefined
}
/** One second of speech and the pause after it. */
export async function utter() {
  await sound(0, 500)
  await sound(0.2, 1000)
  await sound(0, 2000)
}

export function voiceTests() {
  beforeEach(() => {
    level = 0
    Object.assign(counts, { recorders: 0, closed: 0 })
    for (const list of [cuts, tracks, players]) list.length = 0
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'performance'] })
    browser()
  })
  afterEach(() => {
    leave()
    useChatStore().forget()
    vi.useRealTimers()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })
}

export const start = 'Talk with the agent'
export const stop = 'End the voice conversation'
