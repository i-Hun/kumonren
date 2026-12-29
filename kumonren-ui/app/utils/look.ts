/** Red is not here: it means that something waits for you or failed. */
export const mainColors = [
  { name: 'Blue', hex: '#1a5fe0' },
  { name: 'Teal', hex: '#0b7a75' },
  { name: 'Green', hex: '#2c7d32' },
  { name: 'Yellow', hex: '#f5c211' },
  { name: 'Orange', hex: '#e8650a' },
  { name: 'Pink', hex: '#c2297f' },
  { name: 'Violet', hex: '#6d43d9' },
  { name: 'Graphite', hex: '#3d434b' },
]

export const colorKey = 'main-color'

export const isColor = (text: unknown): text is string =>
  typeof text === 'string' && /^#[0-9a-f]{6}$/i.test(text)

export function readColor(): string {
  try {
    const kept = localStorage.getItem(colorKey)
    if (isColor(kept)) return kept
  } catch {
    // Without a storage there is nothing to read.
  }
  return mainColors[0]!.hex
}

export function writeColor(color: string) {
  try {
    localStorage.setItem(colorKey, color)
  } catch {
    // Without a storage the choice lasts until the page is closed.
  }
}
