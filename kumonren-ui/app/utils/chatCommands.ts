export type ChatCommand = 'stop' | 'retry' | 'undo' | 'compact' | 'help'

export const chatCommands: readonly ChatCommand[] = ['stop', 'retry', 'undo', 'compact', 'help']

/** A command is a slash and its word, alone in the message. */
export function commandOf(text: string): ChatCommand | undefined {
  const written = text.trim().toLowerCase()
  return chatCommands.find((command) => written === `/${command}`)
}
