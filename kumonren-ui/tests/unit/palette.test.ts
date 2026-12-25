import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { contrast, palette } from '../../app/utils/palette'

const root = new URL('../../', import.meta.url)
const read = (path: string) => readFileSync(new URL(path, root), 'utf8')
const css = read('app/assets/css/main.css')
const config = read('app/app.config.ts')
/** How much of its own color a solid red button keeps under the pointer. */
const hover = Number(/hover:bg-error\/(\d+)/.exec(config)?.[1]) / 100

/** A color of `main.css` in one theme. */
function fixed(token: string, dark: boolean): string {
  const block = css.slice(css.indexOf(dark ? '\n.dark {' : '\n.light {'))
  return new RegExp(`${token}: (#[0-9a-f]{6});`).exec(block)![1]!
}

/** Mulberry32: the same colors in every run. */
function colors(count: number): string[] {
  let seed = 381
  const random = () => {
    seed = (seed + 0x6d2b79f5) | 0
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
  return Array.from(
    { length: count },
    () =>
      `#${Math.floor(random() * 0x1000000)
        .toString(16)
        .padStart(6, '0')}`,
  )
}

const edges = [
  '#ffffff',
  '#000000',
  '#fefefe',
  '#010101',
  '#ffff00',
  '#ff0000',
  '#00ff00',
  '#0000ff',
  '#808080',
]
const mains = [...edges, ...colors(1000)]

const mix = (one: string, other: string, part: number) =>
  `#${[1, 3, 5]
    .map((at) =>
      Math.round(
        parseInt(one.slice(at, at + 2), 16) * part +
          parseInt(other.slice(at, at + 2), 16) * (1 - part),
      )
        .toString(16)
        .padStart(2, '0'),
    )
    .join('')}`

describe.each([false, true])('any main color, dark: %s', (dark) => {
  it('gives text that can be read and edges that can be seen', () => {
    const red = fixed('--ui-error', dark)
    const onRed = fixed('--error-on', dark)
    const bad: string[] = []
    for (const main of mains) {
      const tokens = palette(main, dark)
      const need = (what: string, one: string, other: string, least: number) => {
        const found = contrast(one, other)
        if (!(found >= least)) bad.push(`${main}: ${what} ${found.toFixed(2)}`)
      }
      need('text on the button', tokens['--lead-on']!, tokens['--lead']!, 4.5)
      need('text on its hover', tokens['--lead-on']!, tokens['--lead-hover']!, 4.5)
      need('text on red', onRed, red, 4.5)
      need('text on hovered red', onRed, mix(red, tokens['--ui-bg']!, hover), 4.5)
      need('edge of the button', tokens['--lead-edge']!, tokens['--ui-bg']!, 3)
      for (const ground of ['--ui-bg', '--desk', '--ui-bg-elevated', '--selected']) {
        const on = tokens[ground]!
        for (const ink of ['--lead-ink', '--ui-text-muted', '--ui-text']) {
          need(`${ink} on ${ground}`, tokens[ink]!, on, 4.5)
        }
        need(`error on ${ground}`, red, on, 4.5)
        need(`field edge on ${ground}`, tokens['--ui-border-accented']!, on, 3)
      }
    }
    expect(bad.slice(0, 10)).toEqual([])
  })
})

/** A selection is the main color, let through, on each of the grounds. */
describe.each([false, true])('selected text, dark: %s', (dark) => {
  const rule = /::selection \{([^}]*)\}/.exec(css)![1]!

  it('can be read with any main color', () => {
    expect(rule).toContain('color: var(--ui-text-highlighted);')
    const part = Number(/var\(--lead\) (\d+)%/.exec(rule)![1]) / 100
    const bad = mains.filter((main) => {
      const tokens = palette(main, dark)
      return ['--ui-bg', '--desk', '--ui-bg-elevated', '--selected'].some((ground) => {
        const under = mix(tokens['--lead']!, tokens[ground]!, part)
        return contrast(tokens['--ui-text-highlighted']!, under) < 4.5
      })
    })
    expect(bad.slice(0, 10)).toEqual([])
  })
})

// The fill itself: `--lead-ink` has at least 4.5 on the sheet, as tested above.
it.each(['checkbox', 'radioGroup'])('fills a checked %s with the ink', (name) => {
  expect(config).toMatch(new RegExp(`\\n    ${name}: \\{[^\\n]*(\\n {6,}[^\\n]*)*bg-lead`))
})
