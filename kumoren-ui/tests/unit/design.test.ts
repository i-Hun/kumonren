import { readdirSync, readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'

const root = new URL('../../', import.meta.url)
const read = (path: string) => readFileSync(new URL(path, root), 'utf8')
const css = read('app/assets/css/main.css')
const design = read('../DESIGN.md')
const errorHover = Number(/hover:bg-error\/(\d+)/.exec(read('app/app.config.ts'))?.[1])

type Theme = Record<string, string>

/** The colors of one theme in `main.css`, as six digits. */
function theme(selector: string): Theme {
  const start = css.indexOf(`${selector} {`)
  const block = css.slice(start, css.indexOf('}', start))
  const colors = block.matchAll(/(--ui-[a-z-]+): #([0-9a-f]+);/g)
  return Object.fromEntries(
    [...colors].map(([, name, hex]) => [
      name!,
      `#${hex!.length === 3 ? [...hex!].map((digit) => digit + digit).join('') : hex}`,
    ]),
  )
}

/** The contrast of WCAG 2.2 between two colors. */
function contrast(one: number[], other: number[]): number {
  const luminance = (color: number[]) => {
    const [red, green, blue] = color.map((part) =>
      part <= 0.04045 ? part / 12.92 : ((part + 0.055) / 1.055) ** 2.4,
    )
    return 0.2126 * red! + 0.7152 * green! + 0.0722 * blue!
  }
  const [dark, light] = [luminance(one), luminance(other)].sort((a, b) => a - b)
  return (light! + 0.05) / (dark! + 0.05)
}

const themes = { light: theme('.light'), dark: theme('.dark') }
const inks = ['--ui-text', '--ui-text-muted', '--ui-primary', '--ui-error']
const grounds = ['--ui-bg', '--ui-bg-muted', '--ui-bg-elevated']

describe.each(Object.entries(themes))('the %s theme', (name, colors) => {
  const color = (token: string) => {
    expect(colors, name).toHaveProperty(token)
    const hex = colors[token]!
    return [1, 3, 5].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255)
  }

  it('has text that is easy to read on every ground', () => {
    for (const ink of inks) {
      for (const ground of grounds) {
        expect(contrast(color(ink), color(ground)), `${ink} on ${ground}`).toBeGreaterThan(4.5)
      }
    }
    for (const ground of ['--ui-primary', '--ui-error', '--ui-bg-inverted']) {
      const found = contrast(color('--ui-text-inverted'), color(ground))
      expect(found, `text on ${ground}`).toBeGreaterThan(4.5)
    }
  })

  it.each([
    ['--ui-error', errorHover],
    ['--ui-primary', 75],
  ] as const)('keeps text readable when hovering over a solid %s button', (token, percent) => {
    const background = color('--ui-bg')
    const opacity = percent / 100
    // We mix sRGB channels. Allow a margin above 4.5 because Tailwind mixes in OKLab.
    const fill = color(token).map((part, i) => part * opacity + background[i]! * (1 - opacity))
    expect(contrast(color('--ui-text-inverted'), fill)).toBeGreaterThan(4.7)
    if (token === '--ui-error') expect(percent).toBe(90)
  })

  it('has edges of controls that can be seen', () => {
    for (const ground of grounds) {
      const found = contrast(color('--ui-border-accented'), color(ground))
      expect(found, `edge on ${ground}`).toBeGreaterThan(3)
    }
  })

  it('has one color, and the rest is gray without a tint', () => {
    for (const [token, value] of Object.entries(colors)) {
      const isGray = value.slice(1, 3) === value.slice(3, 5) && value.slice(3, 5) === value.slice(5)
      expect(isGray, token).toBe(token !== '--ui-error')
    }
  })
})

describe('DESIGN.md', () => {
  it('names the values of main.css', () => {
    const rows = [...design.matchAll(/\| `(--ui-[a-z-]+)` \| `(#\w{6})` \| `(#\w{6})` \|/g)]
    expect(rows).toHaveLength(9)
    for (const [, token, light, dark] of rows) {
      expect({ token, light, dark }).toEqual({
        token,
        light: themes.light[token!],
        dark: themes.dark[token!],
      })
    }
  })

  it('lists all four font sizes', () => {
    const rows = [...design.matchAll(/\| `(text-\w+)` \| (\d+) px \|/g)]
    expect(rows).toHaveLength(4)
    for (const [, name, pixels] of rows) {
      expect(css).toContain(`--${name}: ${Number(pixels) / 16}rem;`)
    }
  })

  it.each([
    ['--ui-radius', '--ui-radius'],
    ['max-w-column', '--container-column'],
    ['max-w-menu', '--container-menu'],
  ] as const)('matches the size of %s', (name, property) => {
    const pixels = design.match(new RegExp('`' + name + '` \\((\\d+) px\\)'))?.[1]
    expect(pixels).toBeDefined()
    expect(css).toContain(`${property}: ${Number(pixels) / 16}rem;`)
  })

  it('is followed by every page: no color, size, weight or shadow of its own', () => {
    const files = readdirSync(new URL('app/', root), { recursive: true, encoding: 'utf8' })
    const pages = files.filter((file) => file.endsWith('.vue'))
    expect(pages.length).toBeGreaterThan(30)
    const own = new RegExp(
      [
        /\b(text|bg|border|ring|rounded|shadow|max-w|p|m|gap)-\[/,
        /\b(text|bg|border|ring|fill)-[a-z]+-\d{2,3}\b/,
        /\b(text-(warning|success|info|xl|[3-9]xl)|rounded-(lg|xl|[2-9]xl))\b/,
        /\bfont-(thin|extralight|light|medium|bold|black)\b/,
        /\bshadow-\w|\bstyle="|#[0-9a-f]{6}\b/,
      ]
        .map(({ source }) => source)
        .join('|'),
    )
    for (const page of pages) expect(own.exec(read(`app/${page}`))?.[0], page).toBeUndefined()
  })
})
