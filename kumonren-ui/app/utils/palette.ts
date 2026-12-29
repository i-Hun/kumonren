/** The whole interface from one main color. Every value is computed here, for each theme. */
type Rgb = [number, number, number]
type Lch = [number, number, number]

const toLinear = (x: number) => (x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4)
const toGamma = (x: number) => (x <= 0.0031308 ? x * 12.92 : 1.055 * x ** (1 / 2.4) - 0.055)
const parse = (hex: string) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255) as Rgb

function lchOf(hex: string): Lch {
  const [r, g, b] = parse(hex).map(toLinear) as Rgb
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  const a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
  const bb = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
  return [
    0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
    Math.hypot(a, bb),
    Math.atan2(bb, a),
  ]
}

/** The nearest color of the screen: only the chroma gives way. */
function hexOf([L, C, h]: Lch): string {
  for (let c = C; ; c = Math.max(0, c - 0.002)) {
    const [a, b] = [c * Math.cos(h), c * Math.sin(h)]
    const l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    const m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    const s = (L - 0.0894841775 * a - 1.291485548 * b) ** 3
    const rgb = [
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
    ]
    if (c === 0 || rgb.every((x) => x > -0.0005 && x < 1.0005))
      return (
        '#' +
        rgb
          .map((x) =>
            Math.round(toGamma(Math.min(1, Math.max(0, x))) * 255)
              .toString(16)
              .padStart(2, '0'),
          )
          .join('')
      )
  }
}

function light(hex: string) {
  const [r, g, b] = parse(hex).map(toLinear) as Rgb
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}
export function contrast(a: string, b: string): number {
  const [x, y] = [light(a), light(b)]
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}

/** Moves the lightness, and only as far as every ground needs. */
function until(hex: string, step: number, least: number, grounds: string[]): string {
  const [start, C, h] = lchOf(hex)
  let L = start
  let now = hex
  while (grounds.some((ground) => contrast(now, ground) < least) && (step > 0 ? L < 1 : L > 0))
    now = hexOf([(L += step), C, h])
  return now
}

export function palette(main: string, dark: boolean): Record<string, string> {
  const [, C, h] = lchOf(main)
  // A gray main color gives gray neutrals.
  const tint = Math.min(1, C / 0.12)
  const quiet = (L: number, c: number) => hexOf([L, c * tint, h])
  const bg = dark ? quiet(0.215, 0.009) : '#ffffff'
  const desk = dark ? quiet(0.17, 0.008) : quiet(0.956, 0.009)
  const elevated = dark ? quiet(0.25, 0.01) : quiet(0.97, 0.007)
  const selected = dark ? quiet(0.29, 0.04) : quiet(0.952, 0.019)
  const grounds = [bg, desk, elevated, selected]

  const lead = dark ? until(main, 0.01, 6.5, [bg]) : main
  const ink = until(lead, dark ? 0.01 : -0.01, 4.6, grounds)
  const on = [dark ? '' : '#ffffff', hexOf([0.2, 0.05 * tint, h]), '#ffffff', '#000000'].find(
    (one) => one && contrast(one, lead) >= 4.5,
  )!
  const L = lchOf(lead)[0]
  // Away from its text, so that the text stays readable under the pointer.
  const away = light(on) > light(lead) ? (L < 0.25 ? 0.09 : -0.05) : L > 0.92 ? -0.05 : 0.04
  const hover = hexOf([L + away, lchOf(lead)[1], h])

  const text = dark ? quiet(0.9, 0.007) : quiet(0.36, 0.014)
  const muted = dark ? quiet(0.73, 0.014) : quiet(0.485, 0.017)
  const border = dark ? quiet(0.3, 0.01) : quiet(0.915, 0.009)
  return {
    '--lead': lead,
    '--lead-hover': contrast(on, hover) >= 4.5 ? hover : lead,
    '--lead-on': on,
    '--lead-ink': ink,
    // A pale button on the white sheet needs an edge to be a button.
    '--lead-edge': contrast(lead, bg) < 3 ? ink : lead,
    '--selected': selected,
    '--desk': desk,
    '--ui-primary': lead,
    '--ui-bg': bg,
    '--ui-bg-muted': elevated,
    '--ui-bg-elevated': elevated,
    '--ui-bg-accented': dark ? quiet(0.32, 0.011) : quiet(0.918, 0.011),
    '--ui-border': border,
    '--ui-border-muted': border,
    // The edge of a field needs 3:1.
    '--ui-border-accented': until(
      dark ? quiet(0.5, 0.014) : quiet(0.72, 0.014),
      dark ? 0.01 : -0.01,
      3.05,
      grounds,
    ),
    '--ui-text': text,
    '--ui-text-toned': text,
    '--ui-text-highlighted': dark ? quiet(0.975, 0.004) : quiet(0.2, 0.011),
    '--ui-text-muted': muted,
    '--ui-text-dimmed': muted,
    '--ui-text-inverted': on,
  }
}
