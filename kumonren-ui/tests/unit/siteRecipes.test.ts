import { fileURLToPath } from 'node:url'
import { expect, test } from 'vitest'
import { readRecipes } from '../../site/content/recipes'

test('the guide has the commands of each recipe of the site', () => {
  const root = fileURLToPath(new URL('../../..', import.meta.url))
  for (const { title, commands } of readRecipes(root))
    expect(commands, title).toContain('./deploy/compose/')
})
