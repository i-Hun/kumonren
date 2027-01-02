import { useSessionStore } from '~/stores/session'
import { modes, type Aspect, type AspectValue, type AutonomySettings } from '~/utils/autonomy'
import { outcome, type Failure } from '~/utils/outcome'

type Mode = AutonomySettings['mode']
type Owner = { id: string }
type Mutation = () => Parameters<typeof outcome>[0]

export function usePersonalAutonomy() {
  const api = useHub()
  const session = useSessionStore()
  const read = shallowRef<AutonomySettings>()
  const fresh = ref(false)
  const problem = shallowRef<Failure>()
  const tool = ref('')
  const offered = ref(0)
  const handed = ref<number>()
  const handing = ref(false)
  const switching = shallowRef<{ mode: Mode }>()
  let owner: Owner | undefined

  function isOwner(person: Owner) {
    return owner === person && session.person?.id === person.id
  }

  // A mode choice must wait for earlier writes and their readback.
  let last: Promise<unknown> = Promise.resolve()
  function inTurn<T>(run: (person: Owner) => Promise<T>) {
    const person = owner
    const next = last.then(() => (person && isOwner(person) ? run(person) : undefined))
    last = next
    return next
  }

  async function load(person: Owner) {
    const answer = await outcome(api.GET('/api/v1/autonomy'))
    if (!isOwner(person)) return
    fresh.value = answer.ok
    if (answer.ok) read.value = answer.data
    else problem.value = answer
  }

  function readAgain() {
    return inTurn((person) => {
      problem.value = undefined
      switching.value = undefined
      return load(person)
    })
  }

  useWhenSignedIn(() => {
    const id = session.person?.id
    if (id === undefined) return
    if (id !== owner?.id) {
      owner = { id }
      read.value = undefined
      fresh.value = false
      problem.value = undefined
      tool.value = ''
      offered.value = 0
      handed.value = undefined
      handing.value = false
      switching.value = undefined
    }
    return readAgain()
  })

  async function countWaiting(person: Owner) {
    const answer = await outcome(api.GET('/api/v1/autonomy/waiting'))
    if (!isOwner(person)) return
    if (answer.ok) offered.value = answer.data.cards
    else problem.value = answer
  }

  /** `gives`: the agent may decide more after it, so cards may wait for it now. */
  async function applyChange(person: Owner, send: Mutation, gives: boolean) {
    switching.value = undefined
    problem.value = undefined
    handed.value = undefined
    const done = await outcome(send())
    if (!isOwner(person)) return false
    if (!done.ok) problem.value = done
    await load(person)
    // An offer on the screen follows every later change.
    if (done.ok && isOwner(person) && (gives || offered.value > 0)) await countWaiting(person)
    return done.ok && isOwner(person)
  }

  const change = (send: Mutation, gives: boolean) =>
    inTurn((person) => applyChange(person, send, gives))
  const switchTo = (person: Owner, mode: Mode) =>
    applyChange(
      person,
      () => api.PUT('/api/v1/autonomy/mode', { body: { mode } }),
      mode !== 'limited',
    )

  function chooseMode(value: unknown) {
    const mode = modes.find((one) => one === value)
    if (!mode) return
    switching.value = undefined
    return inTurn(async (person) => {
      switching.value = undefined
      const held = read.value
      if (!fresh.value || !held || mode === held.mode) return
      if (held.hasModeResetOverrides) switching.value = { mode }
      else await switchTo(person, mode)
    })
  }

  function confirmSwitch() {
    const pending = switching.value
    if (!pending) return
    return inTurn(async (person) => {
      // A new choice, reload or rule change invalidates the displayed confirmation.
      if (switching.value !== pending) return
      switching.value = undefined
      const held = read.value
      if (fresh.value && held && pending.mode !== held.mode) await switchTo(person, pending.mode)
    })
  }

  const setAspect = (id: Aspect['id'], value: AspectValue | null) =>
    change(
      () => api.PUT('/api/v1/autonomy/aspects/{id}', { params: { path: { id } }, body: { value } }),
      value !== 'ask',
    )
  const undoAll = () => change(() => api.DELETE('/api/v1/autonomy/changes'), true)
  // Without its rule a tool may be the agent's to decide.
  const setTool = (name: string, value: AspectValue | null) =>
    change(
      () => api.PUT('/api/v1/autonomy/tools', { body: { tool: name, value } }),
      value !== 'ask',
    )

  async function addTool() {
    const name = tool.value.trim()
    if (name === '') return
    if ((await setTool(name, 'ask')) && tool.value.trim() === name) tool.value = ''
  }

  function handOver() {
    const person = owner
    if (!person || !isOwner(person) || handing.value) return
    handing.value = true
    return inTurn(async (person) => {
      if (fresh.value) problem.value = undefined
      const done = await outcome(api.POST('/api/v1/autonomy/waiting'))
      if (!isOwner(person)) return
      if (done.ok) {
        offered.value = 0
        handed.value = done.data.cards
      } else problem.value = done
    }).finally(() => {
      if (owner === person) handing.value = false
    })
  }

  return {
    read,
    fresh,
    problem,
    readAgain,
    switching,
    chooseMode,
    confirmSwitch,
    setAspect,
    undoAll,
    tool,
    setTool,
    addTool,
    offered,
    handed,
    handing,
    handOver,
  }
}
