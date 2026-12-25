import { mountSuspended } from '@nuxt/test-utils/runtime'
import { expect, it } from 'vitest'
import ErrorNote from '~/components/ErrorNote.vue'
import TurnSteps from '~/components/TurnSteps.vue'
import { turn } from '../hubStandIn'

it('names a step in ink after its muted kind, with the same text', async () => {
  const steps = [
    {
      kind: 'tool_call' as const,
      name: 'send',
      arguments: '{}',
      result: null,
      outcome: 'held' as const,
    },
  ]
  const shown = await mountSuspended(TurnSteps, { props: { turn: turn({ steps }) } })
  expect(shown.get('li').text()).toContain('Tool call: send')
  const name = shown.findAll('li span').find((span) => span.text() === 'send')!
  expect(name.classes()).toEqual(expect.arrayContaining(['font-medium', 'text-highlighted']))
  const kind = shown.findAll('li span').find((span) => span.text() === 'Tool call:')!
  expect(kind.classes()).toContain('text-muted')
})

it('writes what stands under a red title in the color of text', async () => {
  const described = async (title?: string) => {
    const shown = await mountSuspended(ErrorNote, { props: { title, text: 'Why' } })
    return shown.get('[data-slot=description]').classes()
  }
  expect(await described('What')).toContain('text-default')
  expect(await described()).not.toContain('text-default')
})
