import { describe, expect, it } from 'vitest'
import { addEntry, entriesOf, newAgent } from '../../app/utils/agentFile'

const file = (top: string) => `---\nname: on-call\n${top}---\nLook first.\n`

describe('the lists at the top of an agent', () => {
  it('adds to an empty, a filled and a missing list', () => {
    expect(addEntry(newAgent('a'), 'tools', 'sandbox')).toContain('\ntools: [sandbox]\n')
    expect(addEntry(file('tools: [send]\n'), 'tools', 'jira/*')).toBe(
      file('tools: [send, jira/*]\n'),
    )
    expect(addEntry(file(''), 'skills', 'company/tone')).toBe(file('skills: [company/tone]\n'))
  })

  it('adds to a list with a line for each name', () => {
    const top = 'skills:\n  - company/tone\n  - team/ops/incident\ntools: [send]\n'
    expect(entriesOf(file(top), 'skills')).toEqual(['company/tone', 'team/ops/incident'])
    expect(addEntry(file(top), 'skills', 'company/x')).toBe(
      file('skills:\n  - company/tone\n  - team/ops/incident\n  - company/x\ntools: [send]\n'),
    )
  })

  it('changes nothing that is there already', () => {
    const text = file('tools: ["jira/create_issue", send]\n')
    expect(entriesOf(text, 'tools')).toEqual(['jira/create_issue', 'send'])
    expect(addEntry(text, 'tools', 'jira/create_issue')).toBe(text)
  })

  it.each([
    'no front matter',
    file('tools: send\n'),
    file('tools: [send,\n  sandbox]\n'),
    file('tools: [send] # why\n'),
    file('tools:\n  - send # why\n'),
  ])('leaves a form that it cannot add to: %s', (text) => {
    expect(entriesOf(text, 'tools')).toBeNull()
    expect(addEntry(text, 'tools', 'sandbox')).toBeNull()
  })
})
