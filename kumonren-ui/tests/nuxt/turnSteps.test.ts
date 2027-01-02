import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import ConversationView from '~/components/ConversationView.vue'
import { useChatStore } from '~/stores/chat'
import {
  conversation,
  done,
  ended,
  event,
  hubStandIn,
  json,
  numbered,
  openStream,
  refused,
  stepsPage,
  turn,
} from '../hubStandIn'

const read = 'GET /api/v1/sessions/one'
const steps = '/api/v1/turns/t1/steps'

const model = (outcome: 'answered' | 'not_yet') =>
  ({ kind: 'model_call', model: 'm-1', outcome, spare: false }) as const
const tool = (name: string, result: string | null) => {
  const outcome = result === null ? ('started' as const) : ('returned' as const)
  return { kind: 'tool_call', name, arguments: '{}', outcome, result } as const
}

async function open(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn({
    'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'] })],
    'GET /api/v1/written-agents': [json({ agents: [] })],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  const page = await mountSuspended(ConversationView, {
    props: { address: { team: null, name: 'one' } },
  })
  await flushPromises()
  const shown = () => page.findAll('ol > li').map((step) => step.text().replace(/\s+/g, ' '))
  const asked = () => hub.to('GET', steps).map(({ query }) => query.after)
  return { page, shown, asked }
}

afterEach(() => {
  useChatStore().forget()
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

describe('the steps of a conversation', () => {
  it('of a live turn are read by the page and then only as far as they are new', async () => {
    const stream = openStream()
    const [one, two, three] = numbered(model('answered'), tool('first', null), model('not_yet'))
    const [, result, answer] = numbered(model('answered'), tool('first', 'ok'), model('answered'))
    const live = (step_count: number) => json(conversation(turn({ step_count })))
    const { page, shown, asked } = await open({
      [read]: [live(2), live(3), json(conversation(done('Ready', { step_count: 3 })))],
      'GET /api/v1/turns/t1/events': [stream.answer, ended],
      [`GET ${steps}`]: [
        stepsPage([one!], '1', true),
        stepsPage([two!], '2'),
        // The call that is shown has its result now.
        stepsPage([result!, three!], '3'),
        stepsPage([answer!], '4'),
      ],
    })
    expect(asked()).toEqual([undefined, '1'])
    expect(shown()).toEqual([
      'Model call: m-1',
      'Tool call: first{}Started; the result is not there yet',
    ])
    expect(page.get('summary').text()).toContain('Working, 1 step done')

    stream.send(event(1))
    await flushPromises()
    expect(asked()).toEqual([undefined, '1', '2'])
    expect(shown()).toEqual([
      'Model call: m-1',
      'Tool call: first{}ok',
      'Model call: m-1No answer recorded yet',
    ])

    // The end decides what stayed open, so the turn is read a last time.
    stream.send(event(2, 'turn.done'))
    await flushPromises()
    expect(shown().at(-1)).toBe('Model call: m-1')
    const count = asked().length
    await useChatStore().refresh()
    expect(asked()).toHaveLength(count)
    page.unmount()
  })

  it('of a finished turn are read when the person opens them', async () => {
    const { page, shown, asked } = await open({
      [read]: [json(conversation(done('Ready', { step_count: 2 })))],
      [`GET ${steps}`]: [stepsPage(numbered(model('answered'), tool('first', 'ok')))],
    })
    expect(page.get('summary').text()).toContain('2 steps, $0.00')
    expect(asked()).toEqual([])

    const list = page.get('details')
    ;(list.element as HTMLDetailsElement).open = true
    await list.trigger('toggle')
    await flushPromises()
    expect(shown()).toEqual(['Model call: m-1', 'Tool call: first{}ok'])
    await list.trigger('toggle')
    await flushPromises()
    expect(asked()).toEqual([undefined])
    page.unmount()
  })

  it('of a failed turn are in sight, and a failed reading goes on by itself', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const failed = turn({ state: 'failed', code: 'engine_died', step_count: 1 })
    const { page, shown, asked } = await open({
      [read]: [json(conversation(failed))],
      [`GET ${steps}`]: [refused('try_again', 503), stepsPage(numbered(model('answered')))],
    })
    expect(shown()).toEqual([])
    expect(page.get('details').text()).toContain('Loading…')
    await vi.advanceTimersByTimeAsync(3000)
    await flushPromises()
    expect(shown()).toEqual(['Model call: m-1'])
    expect(asked()).toHaveLength(2)
    page.unmount()
  })
})
