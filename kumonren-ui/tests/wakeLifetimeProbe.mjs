import assert from 'node:assert/strict'
import { registerHooks } from 'node:module'
import { setImmediate } from 'node:timers/promises'
import { Window } from 'happy-dom'

// Run in an isolated Node process with --expose-gc. The browser stand-in holds
// only a weak reference during native startup, as Chromium does in its pack check.
const window = new Window()
Object.assign(globalThis, {
  window,
  document: window.document,
  SVGElement: window.SVGElement,
  Element: window.Element,
})
const { computed, createApp, h, onBeforeUnmount, onMounted, ref, watch } = await import('vue')
const route = { currentRoute: ref({ fullPath: '/one' }) }
Object.assign(globalThis, {
  computed,
  onBeforeUnmount,
  onMounted,
  ref,
  watch,
  useRouter: () => route,
})

const aliases = {
  '~/stores/session':
    'data:text/javascript,export const useSessionStore = () => ({ person: { id: "ada" } })',
  '~/utils/i18n':
    'data:text/javascript,export const language = () => "en"; export const t = key => key',
  '~/utils/microphoneLease': new URL('../app/utils/microphoneLease.ts', import.meta.url).href,
}
registerHooks({
  resolve(specifier, context, nextResolve) {
    return nextResolve(aliases[specifier] ?? specifier, context)
  },
})

const { useWakePhrase } = await import('../app/composables/useWakePhrase.ts')
const { claimMicrophone, microphoneBusy } = await import('../app/utils/microphoneLease.ts')
let device
let starts = 0
let aborts = 0
window.SpeechRecognition = class extends EventTarget {
  static available = async () => 'available'
  processLocally = false

  constructor() {
    super()
    device = new WeakRef(this)
  }
  start() {
    starts++
  }
  abort() {
    aborts++
  }
}

const box = {
  available: () => true,
  ready: () => true,
  page: () => '/one',
  talking: () => false,
  talk: () => assert.fail('a cancelled recognizer must not start a voice conversation'),
  endTalk: () => {},
}

async function retire(hold = false) {
  const app = createApp({
    setup(_, { expose }) {
      const wake = useWakePhrase(box)
      expose({ arm: wake.arm })
      return () => h('p', wake.status.value)
    },
  })
  const composer = app.mount(document.createElement('div'))
  await composer.arm()
  await collect()
  const live = device.deref()
  assert(live, 'mounted composer keeps its native startup alive')
  app.unmount()
  return hold ? live : undefined
}

async function collect() {
  for (let i = 0; i < 12; i++) {
    await setImmediate()
    globalThis.gc()
  }
}

function finish(terminal, live = device.deref()) {
  assert(live, 'the lease must retain the unmounted recognizer until terminal notification')
  assert.equal(microphoneBusy.value, true)
  assert.equal(
    claimMicrophone(),
    undefined,
    'another composer must not claim the pending microphone',
  )
  if (terminal === 'end') {
    const before = aborts
    live.dispatchEvent(new Event('start'))
    live.dispatchEvent(new Event('audiostart'))
    assert.equal(aborts, before + 2, 'late startup after unmount is aborted')
    live.dispatchEvent(new Event('end'))
  } else {
    live.dispatchEvent(Object.assign(new Event('error'), { error: 'language-not-supported' }))
  }
  assert.equal(microphoneBusy.value, false)
  const release = claimMicrophone()
  assert(release, 'terminal notification makes the microphone available again')
  release()
}

// Control: with an independent strong reference, the native event can always release the lease.
finish('end', await retire(true))

for (const terminal of ['end', 'language error without end']) {
  const before = { starts, aborts }
  await retire()
  assert.equal(starts, before.starts + 1)
  assert.equal(aborts, before.aborts + 1, 'unmount requests abort during native startup')
  await collect()
  finish(terminal)
  await collect()
  assert.equal(device.deref(), undefined, 'terminal cleanup no longer retains the recognizer')
  console.log(
    `Unmounted recognizer retained until ${terminal}, then collected and microphone released.`,
  )
}
