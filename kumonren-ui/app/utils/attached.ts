import type { ChatFile } from '~/types/chat'
import { numberText, t } from './i18n'

/** A file as a message names it. */
export type Attached = Pick<ChatFile, 'id' | 'name' | 'bytes'>

// The hub writes one such line for each file at the end of the message.
const line = /^\[attached file ([0-9a-f]{32}): (.+), (\d+) bytes\]$/

/** What the person wrote, and the files that they sent with it. */
export function splitMessage(message: string): { text: string; files: Attached[] } {
  const lines = message.split('\n')
  const files: Attached[] = []
  for (let found = line.exec(lines.at(-1) ?? ''); found; found = line.exec(lines.at(-1) ?? '')) {
    files.unshift({ id: found[1]!, name: found[2]!, bytes: Number(found[3]) })
    lines.pop()
  }
  if (files.length > 0 && lines.at(-1) === '') lines.pop()
  return { text: lines.join('\n'), files }
}

export function sizeText(bytes: number): string {
  if (bytes < 1000) return t('chat.bytes', { n: numberText(bytes) })
  if (bytes < 1_000_000) return t('chat.kilobytes', { n: numberText(Math.round(bytes / 1000)) })
  return t('chat.megabytes', {
    n: numberText(bytes / 1_000_000, { minimumFractionDigits: 1, maximumFractionDigits: 1 }),
  })
}
