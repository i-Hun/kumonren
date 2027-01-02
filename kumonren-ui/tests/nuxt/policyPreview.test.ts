import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import PolicyPreview from '~/components/PolicyPreview.vue'
import { hubStandIn, json } from '../hubStandIn'

const decision = (decision: string, reason: string, approvers: object[] = []) => ({
  decision,
  reason,
  approvers,
  missing: [] as string[],
})

const row = (tool: string | null, changed: boolean, after: object) => ({
  person: tool ? { id: 'p1', name: 'Bob' } : null,
  team: null,
  tool,
  changed,
  before: decision('allow', 'mark'),
  after,
})

describe('the preview of a change of the rules', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('sends the change and shows only what is decided differently', async () => {
    const hub = hubStandIn({
      'GET /api/v1/approval-rules': [json({ rules: [], people: [{ id: 'p2', name: 'Ann' }] })],
      'POST /api/v1/policy-preview': [
        json({
          revision: 'r1',
          autonomy: { current: 'full', draft: 'critical' },
          rows: [
            row('crm/drop', true, decision('ask', 'rule', [{ id: 'p2', name: 'Ann' }])),
            row('crm/find', false, decision('allow', 'mark')),
            row(null, true, decision('deny', 'no_server')),
          ],
          gaps: [{ gap: 'unknown_tool', tool: 'crm/none' }],
        }),
      ],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const page = await mountSuspended(PolicyPreview)
    await flushPromises()
    const select = page.getComponent({ name: 'USelect' })
    expect(select.props('items')).toContainEqual({
      value: 'critical',
      label: 'Asks about critical actions',
    })
    select.vm.$emit('update:modelValue', 'critical')
    await page.get('input[name="preview-tool"]').setValue(' crm/drop ')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('POST', '/api/v1/policy-preview')[0]?.body).toEqual({
      autonomy: 'critical',
      rules: [{ tool: 'crm/drop', approvers: [] }],
    })
    const text = page.get('[role="status"]').text()
    expect(text).toContain('Calls checked: 3. Decided differently: 2.')
    expect(text).toContain('Now: allowed (the tool is marked allow)')
    expect(text).toContain('With the change: asks Ann (a rule)')
    expect(text).toContain('A server that you may not see')
    expect(text).toContain('No server that you manage has the tool crm/none,')
    expect(text).not.toContain('crm/find')
    page.unmount()
  })
})
