const shades = [50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 950]

/**
 * The CSS that the color plugin of Nuxt UI writes into a `<style>` element at
 * run time, for the colors of the application configuration.
 */
export function colorVariables(colors: Record<string, string>): string {
  const palette = Object.entries(colors).flatMap(([role, color]) => {
    // Nuxt UI keeps the Tailwind `neutral` gray under another name.
    const source = color === 'neutral' ? 'old-neutral' : color
    return shades.map((shade) => `--ui-color-${role}-${shade}: var(--color-${source}-${shade});`)
  })
  const roles = Object.keys(colors).filter((role) => role !== 'neutral')
  const at = (shade: number) =>
    roles.map((role) => `--ui-${role}: var(--ui-color-${role}-${shade});`)
  return `@layer theme {
  :root, :host { ${palette.join('\n    ')} }
  :root, :host, .light { ${at(500).join('\n    ')} }
  .dark { ${at(400).join('\n    ')} }
}
`
}
