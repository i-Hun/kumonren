/** The hues of `main.css`. */
const hues = 8

export interface Face {
  letters: string
  hue: number
}

/** One or two letters and a color for the mark of a person or an agent. */
export function face(name: string): Face {
  const words = name.split(/[^\p{L}\p{N}]+/u).filter(Boolean)
  // "Team" says the kind, not which one.
  if (words.length > 1 && words[0] === 'Team') words.shift()
  const [first = '', second] = words
  const letters = second ? [...first][0]! + [...second][0]! : [...first].slice(0, 2).join('')
  let sum = 0
  for (const letter of name) sum = (sum * 31 + letter.codePointAt(0)!) % 1_000_003
  return { letters: letters.toUpperCase(), hue: sum % hues }
}
