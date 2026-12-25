import { readdirSync, readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { palette } from '../../app/utils/palette'

const root = new URL('../../', import.meta.url)
const read = (path: string) => readFileSync(new URL(path, root), 'utf8')
const css = read('app/assets/css/main.css')
const design = read('../DESIGN.md')

describe('DESIGN.md', () => {
  it('names the values of the default main color', () => {
    const rows = [...design.matchAll(/\| `(--[a-z-]+)` \| `(#\w{6})` \| `(#\w{6})` \|/g)]
    expect(rows).toHaveLength(12)
    const light = palette('#1a5fe0', false)
    const dark = palette('#1a5fe0', true)
    for (const [, token, one, other] of rows) {
      expect({ token, light: one, dark: other }).toEqual({
        token,
        light: light[token!],
        dark: dark[token!],
      })
    }
  })

  it('names the red of main.css', () => {
    const [, light, dark] = /`--ui-error`, is `(#\w{6})` in the light theme and `(#\w{6})`/.exec(
      design,
    )!
    expect(css).toMatch(new RegExp(`\\.light \\{\\s+--ui-error: ${light};`))
    expect(css).toMatch(new RegExp(`\\.dark \\{\\s+--ui-error: ${dark};`))
  })

  it('has no shade of the main color in main.css', () => {
    expect(css).not.toMatch(/--(lead|lead-[a-z]+|ui-primary|selected|desk)\s*:/)
  })

  it('lists all seven font sizes', () => {
    const rows = [...design.matchAll(/\| `(text-\w+)` \| (\d+) px \|/g)]
    expect(rows).toHaveLength(7)
    for (const [, name, pixels] of rows) {
      expect(css).toContain(`--${name}: ${Number(pixels) / 16}rem;`)
    }
  })

  it('writes each size once', () => {
    expect(css).not.toMatch(/--spacing-(menu|list)/)
    expect(read('app/layouts/default.vue')).not.toMatch(/\d+(\.\d+)?rem/)
  })

  it.each([
    ['--ui-radius', '--ui-radius'],
    ['max-w-column', '--container-column'],
    ['max-w-talk', '--container-talk'],
    ['w-menu', '--container-menu'],
    ['w-list', '--container-list'],
  ] as const)('matches the size of %s', (name, property) => {
    const pixels = new RegExp('`' + name + '`\\s+\\((\\d+) px\\)').exec(design)?.[1]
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
        /\b(text-(warning|success|info|[4-9]xl)|rounded-[2-9]xl)\b/,
        /\bfont-(thin|extralight|light|black|extrabold)\b/,
        /\bshadow-\w|\bstyle="|#[0-9a-f]{6}\b/,
      ]
        .map(({ source }) => source)
        .join('|'),
    )
    for (const page of pages) {
      let source = read(`app/${page}`)
      // The dots of the colors to choose from are the one style in the markup, and
      // the advice on a wrong color names one.
      if (page === 'pages/appearance.vue') {
        source = source
          .replace(/:style="\{ backgroundColor: [\w.]+ \}"/, '')
          .replace('Six digits, like #1a5fe0', '')
      }
      expect(own.exec(source)?.[0], page).toBeUndefined()
    }
  })
})
