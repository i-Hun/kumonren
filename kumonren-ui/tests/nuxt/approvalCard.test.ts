import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { defineComponent, h, nextTick, ref } from 'vue'
import ApprovalCard from '~/components/ApprovalCard.vue'
import { conversation, hubStandIn, json } from '../hubStandIn'

describe('the card of a question', () => {
  const approval = {
    id: 'a1',
    tool: 'send',
    arguments: '{"text":"Hello <b>Samara</b>"}',
    action_digest: 'sha256:1',
    expires_at: '2026-12-24T13:30:00Z',
    earlier_outcome_unknown: false,
    waits_for: [] as string[],
  }

  it('changes the decision language without changing the tool or arguments', async () => {
    const { $i18n } = useNuxtApp()
    const card = await mountSuspended(ApprovalCard, { props: { approval, turnId: 't1' } })
    const previous = $i18n.locale.value
    try {
      $i18n.locale.value = 'ru'
      await nextTick()
      expect(card.get('h2').text()).toBe('Разрешить вызов send?')
      expect(card.findAll('button').map((button) => button.text())).toEqual([
        'Отклонить',
        'Разрешить',
      ])
      expect(card.get('pre').element.textContent).toBe(approval.arguments)
    } finally {
      $i18n.locale.value = previous
      card.unmount()
    }
  })

  it('shows the exact arguments, in sight and nothing instead of them', async () => {
    // Reading it as JSON would change the number and drop the first `to`.
    const text = '{"to":"<b>ann</b>","to":"bob","sum":12345678901234567890}'
    const props = { approval: { ...approval, arguments: text }, turnId: 't1' }
    const card = await mountSuspended(ApprovalCard, { props })
    expect(card.find('pre').element.textContent).toBe(text)
    expect(card.find('details').exists()).toBe(false)
    expect(card.text()).not.toContain('12345678901234567000')
    expect(card.text().split('bob')).toHaveLength(2)
    expect(card.find('time').attributes('datetime')).toBe(approval.expires_at)
    expect(card.text()).not.toContain('may have been sent')
    expect(card.find('h2').text()).toBe('Allow send?')
  })

  it('names who it waits for, and has no button for anybody else', async () => {
    const props = { approval: { ...approval, waits_for: ['Ann', 'Ben'] }, turnId: 't1' }
    const card = await mountSuspended(ApprovalCard, { props })
    expect(card.text()).toContain('Only Ann, Ben can allow this call')
    expect(card.findAll('button')).toHaveLength(0)
  })

  it('reads the arguments as fields and keeps the text the hub sent', async () => {
    const text = '{"to":"Ann","text":"Hello\\nSamara","sum":12345678901234567890,"cc":[1, 2]}'
    const props = { approval: { ...approval, arguments: text }, turnId: 't1' }
    const card = await mountSuspended(ApprovalCard, { props })
    expect(card.findAll('dt').map((name) => name.text())).toEqual(['to', 'text', 'sum', 'cc'])
    expect(card.findAll('dd').map((value) => value.element.textContent)).toEqual([
      'Ann',
      'Hello\nSamara',
      '12345678901234567890',
      '[1, 2]',
    ])
    expect(card.find('details pre').element.textContent).toBe(text)
  })

  it('labels the destination of a skill undo without changing the exact call', async () => {
    const text = '{"name":"example","version":5,"moves":8,"action":"undo","destination":2}'
    const card = await mountSuspended(ApprovalCard, {
      props: { approval: { ...approval, tool: 'skills', arguments: text }, turnId: 't1' },
    })
    const destination = card.findAll('dt').find((name) => name.text() === 'Restore to version')
    expect(destination?.element.nextElementSibling?.textContent).toBe('2')
    expect(card.find('details pre').element.textContent).toBe(text)
  })

  async function shown(text: string) {
    const props = { approval: { ...approval, arguments: text }, turnId: 't1' }
    const card = await mountSuspended(ApprovalCard, { props })
    return {
      names: card.findAll('dt').map((name) => name.element.textContent),
      values: card.findAll('dd').map((value) => value.element.textContent),
      card,
    }
  }

  it('shows keys that differ only by white space differently', async () => {
    const { names, card } = await shown(
      '{"to":"a","to ":"b","to\\n":"c"," to":"d","\\"to \\"":"e"}',
    )
    expect(names).toEqual(['to', '"to "', '"to\\n"', '" to"', '"\\"to \\""'])
    for (const name of card.findAll('dt')) expect(name.classes()).toContain('whitespace-pre-wrap')
    expect(card.findAll('dt').map((name) => name.classes().includes('font-mono'))).toEqual([
      false,
      true,
      true,
      true,
      true,
    ])
  })

  it('never decodes a control character that would not be seen', async () => {
    // U+009B and U+007F may stand in JSON as they are.
    const { names, values } = await shown(
      '{"a":"x\\u0000y","b":"\\r\\n","c":"\u009b2J","d":["\u007f"],"e":"tab\\tand\\nline","f\u0085":1}',
    )
    expect(values).toEqual([
      '"x\\u0000y"',
      '"\\r\\n"',
      '"\\u009b2J"',
      '["\\u007f"]',
      'tab\tand\nline',
      '1',
    ])
    expect(names.at(-1)).toBe('"f\\u0085"')
  })

  it('quotes a string that reads as another type of JSON', async () => {
    const { values } = await shown(
      '{"a":"123","b":123,"c":"true","d":"null","e":"[1, 2]","f":"{\\"x\\":1}","g":"\\"123\\""}',
    )
    expect(values).toEqual([
      '"123"',
      '123',
      '"true"',
      '"null"',
      '"[1, 2]"',
      '"{\\"x\\":1}"',
      '"\\"123\\""',
    ])
  })

  it('names a list of calls by what it is', async () => {
    const list = 'A plan of 2 calls, one after another.\n1. a/b\n   c: d'
    const props = { approval: { ...approval, tool: 'call_tools', arguments: list }, turnId: 't1' }
    const card = await mountSuspended(ApprovalCard, { props })
    expect(card.find('h2').text()).toBe('Allow these calls?')
    expect(card.find('pre').element.textContent).toBe(list)
  })

  it('warns when an earlier call may have been sent', async () => {
    const props = { approval: { ...approval, earlier_outcome_unknown: true }, turnId: 't1' }
    const card = await mountSuspended(ApprovalCard, { props })
    expect(card.text()).toContain('it may have been sent')
    expect(card.find('[role="alert"]').exists()).toBe(false)
  })
})

describe('a private approval', () => {
  const approval = {
    id: 'a1',
    tool: 'send',
    arguments: 'Body withheld.',
    private_review: true,
    action_digest: 'sha256:1',
    expires_at: '2026-12-24T13:30:00Z',
    earlier_outcome_unknown: false,
    waits_for: [],
  }
  const address = { team: null, name: 'one' }
  const body = '\nHello <b>Samara</b>\n\n  '
  const review = { body, review_proof: 'reviewed', action_digest: approval.action_digest }

  async function start(routes: Parameters<typeof hubStandIn>[0], team: string | null = null) {
    const session = team === null ? '/api/v1/sessions/one' : `/api/v1/teams/${team}/sessions/one`
    const hub = hubStandIn({ [`GET ${session}`]: [json(conversation())], ...routes })
    vi.stubGlobal('fetch', hub.fetch)
    const card = await mountSuspended(ApprovalCard, { props: { approval, turnId: 't1' } })
    const chat = useChatStore()
    await chat.open({ ...address, team })
    const button = (text: string) => card.findAll('button').find((one) => one.text() === text)!
    return { card, chat, hub, button }
  }

  afterEach(() => {
    useChatStore().close()
    vi.unstubAllGlobals()
  })

  it.each([null, 'ops'])('requires literal review before approving in %s', async (team) => {
    const session = team === null ? '/api/v1/sessions/one' : `/api/v1/teams/${team}/sessions/one`
    const path = `${session}/turns/t1/approvals/a1`
    const { card, hub, button } = await start(
      {
        [`GET ${path}`]: [json(review)],
        [`POST ${path}`]: [json({ state: 'approved', replayed: false })],
      },
      team,
    )
    try {
      expect(button('Approve').element.disabled).toBe(true)
      expect(button('Deny').element.disabled).toBe(false)
      expect(hub.to('GET', path)).toEqual([])
      expect(card.text()).not.toContain('Samara')

      await button('Review private body').trigger('click')
      await flushPromises()
      expect(card.findAll('pre').some((pre) => pre.element.textContent === body)).toBe(true)
      expect(card.find('b').exists()).toBe(false)
      expect(button('Approve').element.disabled).toBe(false)

      await button('Approve').trigger('click')
      await flushPromises()
      expect(hub.to('POST', path).map((request) => request.body)).toEqual([
        { decision: 'approve', action_digest: approval.action_digest, review_proof: 'reviewed' },
      ])
    } finally {
      card.unmount()
    }
  })

  it('does not reveal a body for a different digest and can still deny', async () => {
    const path = '/api/v1/sessions/one/turns/t1/approvals/a1'
    const { card, hub, button } = await start({
      [`GET ${path}`]: [json({ ...review, action_digest: 'sha256:other' })],
      [`POST ${path}`]: [json({ state: 'denied', replayed: false })],
    })
    try {
      await button('Review private body').trigger('click')
      await flushPromises()
      expect(card.text()).not.toContain('Samara')
      expect(button('Approve').element.disabled).toBe(true)

      await button('Deny').trigger('click')
      await flushPromises()
      expect(hub.to('POST', path).map((request) => request.body)).toEqual([
        { decision: 'deny', action_digest: approval.action_digest },
      ])
    } finally {
      card.unmount()
    }
  })

  it('drops late review responses even when returning to the same conversation', async () => {
    const path = '/api/v1/sessions/one/turns/t1/approvals/a1'
    const late = Promise.withResolvers<Response>()
    const { card, chat, hub, button } = await start({
      [`GET ${path}`]: [() => late.promise, json(review)],
    })
    try {
      await button('Review private body').trigger('click')
      await flushPromises()
      expect(hub.to('GET', path)).toHaveLength(1)

      await chat.open(address)
      late.resolve(json(review)())
      await flushPromises()
      expect(card.text()).not.toContain('Samara')
      expect(button('Approve').element.disabled).toBe(true)

      await button('Review private body').trigger('click')
      await flushPromises()
      expect(button('Approve').element.disabled).toBe(false)

      await card.setProps({ approval: { ...approval, action_digest: 'sha256:2' } })
      expect(card.text()).not.toContain('Samara')
      expect(button('Approve').element.disabled).toBe(true)
    } finally {
      card.unmount()
    }
  })
})

describe('the focus of an answered request', () => {
  const approval = {
    id: 'a1',
    tool: 'send',
    arguments: '{}',
    action_digest: 'sha256:1',
    expires_at: '2026-12-24T13:30:00Z',
    earlier_outcome_unknown: false,
    waits_for: [],
  }

  /** The card in a region that can take the focus, and a field outside of both. */
  async function inRegion() {
    const asks = ref(true)
    const page = defineComponent(
      () => () =>
        h('div', [
          h('div', { tabindex: 0, id: 'region' }, [
            asks.value ? h(ApprovalCard, { approval, turnId: 't1' }) : null,
          ]),
          h('input'),
        ]),
    )
    const card = await mountSuspended(page, { attachTo: document.body })
    async function answered() {
      asks.value = false
      await nextTick()
    }
    return {
      card,
      answered,
      region: card.find('#region').element,
      outside: card.find('input').element,
      approve: card.findAll('button')[1]!.element,
    }
  }

  it('goes to the region around it when the card goes', async () => {
    const { card, answered, region, approve } = await inRegion()
    approve.focus()
    // As a browser does with a button that gets disabled.
    approve.blur()
    await answered()
    expect(document.activeElement).toBe(region)
    card.unmount()
  })

  it('stays where the person has put it meanwhile', async () => {
    const { card, answered, outside, approve } = await inRegion()
    approve.focus()
    outside.focus()
    await answered()
    expect(document.activeElement).toBe(outside)
    card.unmount()
  })
})
