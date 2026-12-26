import { describe, expect, it } from 'vitest'
import { readReply } from '../../app/utils/markdown'

const size = 100_000
const fill = (unit: string) => unit.repeat(Math.ceil(size / unit.length)).slice(0, size)

describe('the lexer of replies', () => {
  it.each([
    ['brackets', fill('[')],
    ['stars', fill('*')],
    ['underscores', fill('_')],
    ['backticks', fill('`')],
    ['pipes', fill('|')],
    ['emphasis', '*a '.repeat(size / 6) + 'a* '.repeat(size / 6)],
    ['emphasis in blocks', fill(`${'*a '.repeat(500)}${'a* '.repeat(500)}\n\n`)],
    ['spaces', `a${' '.repeat(size)}b`],
    ['a wide table', `|${'a|'.repeat(20_000)}\n|${'-|'.repeat(20_000)}\n${'x\n'.repeat(10_000)}`],
    ['quotes', fill('>')],
  ])('is not held up by %s', (_, text) => {
    const start = performance.now()
    readReply(text)
    expect(performance.now() - start).toBeLessThan(5000) // a stall takes 16 s and more
  })

  it('still reads a long reply with many names and marks', () => {
    const code = `\`\`\`\n${'some_long_name = other_name\n'.repeat(1500)}\`\`\``
    expect(readReply(`${code}\n\n${'A **bold** word.\n\n'.repeat(500)}`)).not.toBeNull()
  })
})
