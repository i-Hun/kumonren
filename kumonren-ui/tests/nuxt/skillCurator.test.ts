import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import CuratorPage from '~/pages/skill-curator.vue'
import SkillsPage from '~/pages/skills/index.vue'
import { useSessionStore } from '~/stores/session'
import { at, curator, effective, run, settings, unset } from '../curatorStandIn'
import { hubStandIn, json, refused } from '../hubStandIn'

async function open(routes: Parameters<typeof hubStandIn>[0] = curator(), query = '') {
  const standIn = hubStandIn(routes)
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(CuratorPage, { route: `/skill-curator${query}` })
  await flushPromises()
  const button = (label: string) => page.findAll('button').find((one) => one.text() === label)
  const press = async (label: string) => {
    await vi.waitFor(() => expect(button(label)).toBeDefined())
    await button(label)!.trigger('click')
    await flushPromises()
  }
  const submit = async () => {
    await page.find('form').trigger('submit')
    await flushPromises()
  }
  const number = (name: string) => page.find<HTMLInputElement>(`input[name="${name}"]`)
  const shown = (text: string) => vi.waitFor(() => expect(page.text()).toContain(text))
  return { page, standIn, button, press, submit, number, shown }
}

afterEach(() => vi.unstubAllGlobals())

describe('the settings of the curator', () => {
  it('shows what holds and sends every field, null for unset', async () => {
    const { page, standIn, submit, number, shown } = await open({
      ...curator(),
      [`PUT ${at}/settings`]: [settings({ own: { ...unset, stale_days: 10, curation: false } })],
    })

    await shown('Inherited: 20,000')
    expect(number('limit_bytes').element.value).toBe('')
    expect(standIn.to('GET', `${at}/settings`)[0]!.query).toEqual({ scope: 'personal/p1' })
    await number('stale_days').setValue('10')
    await page.findAll('[role="switch"]')[0]!.trigger('click')
    await submit()

    const [sent] = standIn.to('PUT', `${at}/settings`)
    expect(sent!.query).toEqual({ scope: 'personal/p1' })
    expect(sent!.headers.get('x-form-key')).toBe('key')
    expect(sent!.body).toEqual({ ...unset, stale_days: 10, curation: false })
    await shown('Saved.')
  })

  it('can return a switch and a number to the inherited value', async () => {
    const { standIn, press, submit, number } = await open({
      ...curator(),
      [`GET ${at}/settings`]: [
        settings({ own: { ...unset, rebuild: true, every_hours: 5 }, effective }),
      ],
      [`PUT ${at}/settings`]: [settings()],
    })

    await press('Use inherited')
    await number('every_hours').setValue('')
    await submit()

    expect(standIn.to('PUT', `${at}/settings`)[0]!.body).toEqual(unset)
  })

  it('names the field that the hub refuses', async () => {
    const { submit, number, shown } = await open({
      ...curator(),
      [`PUT ${at}/settings`]: [json({ error: 'invalid', field: 'target_bytes' }, 422)],
    })

    await shown('Inherited: 12,000')
    await number('target_bytes').setValue('19999')
    await submit()

    await shown('The field "Target size, bytes" is not valid.')
    expect(number('target_bytes').element.value).toBe('19999')
  })

  it('shows a switch that the administrator turned off', async () => {
    const { page, shown } = await open({
      ...curator(),
      [`GET ${at}/settings`]: [settings({ switched_off: ['merging'] })],
    })

    await shown('Turned off by the administrator.')
    const merging = page.findAll('[role="switch"]')[1]!
    expect(merging.attributes('aria-checked')).toBe('false')
    expect(merging.attributes('disabled')).toBeDefined()
  })

  it('changes nothing for who may only read', async () => {
    const { page, button, number, shown } = await open(curator(false))

    await shown('One skill was too long.')
    await shown('letters')
    for (const one of page.findAll('[role="switch"]'))
      expect(one.attributes('disabled')).toBeDefined()
    expect(number('limit_bytes').attributes('disabled')).toBeDefined()
    for (const label of ['Save settings', 'Run now', 'Undo', 'Restore'])
      expect(button(label)!.attributes('disabled')).toBeDefined()
  })
})

describe('the runs of the curator', () => {
  it('show their report', async () => {
    const { shown } = await open()

    for (const text of [
      'Done',
      'notes/old.md',
      'bills → invoices',
      'Call the old server.',
      'Gone.',
      'It answered 404.',
      'reports',
      'letters',
      'One skill was too long.',
    ])
      await shown(text)
  })

  it('start by a press', async () => {
    const { standIn, press, shown } = await open({
      ...curator(),
      [`POST ${at}/runs`]: [json({ queued: true }, 202)],
    })

    await press('Run now')

    await shown('The run is queued.')
    expect(standIn.to('POST', `${at}/runs`)[0]!.query).toEqual({ scope: 'personal/p1' })
    expect(standIn.to('GET', `${at}/runs`)).toHaveLength(2)
  })

  it('cannot be started for the installation', async () => {
    const { button, shown } = await open(curator(), '?scope=installation')

    await shown('Inherited: 20,000')
    expect(button('Run now')).toBeUndefined()
  })

  it('are read again for another owner', async () => {
    const { page, standIn } = await open()

    await vi.waitFor(() => expect(standIn.to('GET', `${at}/settings`)).toHaveLength(1))
    page.findComponent({ name: 'SelectRoot' }).vm.$emit('update:modelValue', 'team/ops')
    await flushPromises()

    await vi.waitFor(() =>
      expect(standIn.to('GET', `${at}/runs`).at(-1)!.query).toEqual({ scope: 'team/ops' }),
    )
    expect(standIn.to('GET', `${at}/settings`).at(-1)!.query).toEqual({ scope: 'team/ops' })
  })

  it('are undone when done', async () => {
    const { standIn, press, button, shown } = await open({
      ...curator(),
      [`GET ${at}/runs`]: [json({ runs: [run()] }), json({ runs: [run({ state: 'undone' })] })],
      [`POST ${at}/runs/r1/undo`]: [() => new Response(null, { status: 204 })],
    })

    await press('Undo')

    await shown('Undone')
    expect(button('Undo')).toBeUndefined()
    expect(standIn.to('POST', `${at}/runs/r1/undo`)).toHaveLength(1)
    // What a run archived is back.
    expect(standIn.to('GET', `${at}/archive`)).toHaveLength(2)
  })

  it('name the skill that was edited since', async () => {
    const { press, shown } = await open({
      ...curator(),
      [`POST ${at}/runs/r1/undo`]: [json({ error: 'edited_since', skill: 'invoices' }, 409)],
    })

    await press('Undo')

    await shown('The skill invoices was edited after this run, so it cannot be undone.')
  })

  it('say that a run cannot be undone', async () => {
    const { press, shown } = await open({
      ...curator(),
      [`POST ${at}/runs/r1/undo`]: [refused('not_undoable', 409)],
    })

    await press('Undo')

    await shown('This run cannot be undone.')
  })
})

describe('the archive', () => {
  it('restores a skill', async () => {
    const { standIn, press, shown } = await open({
      ...curator(),
      [`GET ${at}/archive`]: [curator()[`GET ${at}/archive`]![0]!, json({ skills: [] })],
      [`POST ${at}/archive/letters/restore`]: [() => new Response(null, { status: 204 })],
    })

    await press('Restore')

    await shown('No skill is archived.')
    expect(standIn.to('POST', `${at}/archive/letters/restore`)[0]!.query).toEqual({
      scope: 'personal/p1',
    })
  })
})

describe('the skills page', () => {
  it('leads to the curator', async () => {
    const standIn = hubStandIn({ 'GET /api/v1/skills': [json({ in_use: [], written: [] })] })
    vi.stubGlobal('fetch', standIn.fetch)

    const page = await mountSuspended(SkillsPage)

    expect(page.find('a[href$="/skill-curator"]').exists()).toBe(true)
  })
})
