import { mountSuspended } from '@nuxt/test-utils/runtime'
import { describe, expect, it } from 'vitest'
import ApprovalCard from '~/components/ApprovalCard.vue'

describe('the card of a question', () => {
  const approval = {
    id: 'a1',
    tool: 'send',
    arguments: '{"text":"Hello <b>Samara</b>"}',
    action_digest: 'sha256:1',
    expires_at: '2026-12-24T13:30:00Z',
    earlier_outcome_unknown: false,
  }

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
