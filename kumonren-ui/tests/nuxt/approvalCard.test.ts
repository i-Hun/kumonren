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
