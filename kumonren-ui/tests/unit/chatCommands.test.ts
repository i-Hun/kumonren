import { describe, expect, it } from 'vitest'
import { commandOf } from '../../app/utils/chatCommands'

describe('a command of the chat', () => {
  it('is a slash and its word, alone', () => {
    expect(commandOf(' /Retry ')).toBe('retry')
    expect(commandOf('/help')).toBe('help')
    expect(commandOf('undo')).toBeUndefined()
    expect(commandOf('/undo the last one')).toBeUndefined()
    expect(commandOf('/start')).toBeUndefined()
  })
})
