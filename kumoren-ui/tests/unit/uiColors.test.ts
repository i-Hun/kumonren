import { describe, expect, it } from 'vitest'
import { colorVariables } from '../../modules/static-ui-colors/colorVariables'

describe('colorVariables', () => {
  it('points every Nuxt UI color at its Tailwind shade', () => {
    const css = colorVariables({ primary: 'green', neutral: 'slate' })

    expect(css).toContain('--ui-color-primary-500: var(--color-green-500);')
    expect(css).toContain('--ui-color-neutral-950: var(--color-slate-950);')
    expect(css).toContain('--ui-primary: var(--ui-color-primary-500);')
    expect(css).toContain('--ui-primary: var(--ui-color-primary-400);')
    expect(css).not.toContain('--ui-neutral:')
  })

  it('takes the Tailwind gray of the same name for neutral', () => {
    const css = colorVariables({ neutral: 'neutral' })

    expect(css).toContain('--ui-color-neutral-50: var(--color-old-neutral-50);')
  })
})
