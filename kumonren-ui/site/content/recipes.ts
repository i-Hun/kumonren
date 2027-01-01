import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export interface Recipe {
  title: string
  text: string
  commands: string
  /** The page of the documentation that has the commands. */
  page: string
  /** Whether the stand-in for the model is not enough. */
  model: boolean
}

const recipes: (Omit<Recipe, 'commands'> & { file: string; heading: string; block: number })[] = [
  {
    title: 'Compare two reports without a model',
    text: 'Builds and starts everything on one computer. Then it asks an agent to compare two example reports and checks the answer. A stand-in takes the place of the model, so no key is needed.',
    file: 'docs/guide/install.md',
    heading: 'On one computer',
    block: 0,
    page: '/docs/guide/install/#on-one-computer',
    model: false,
  },
  {
    title: 'Talk to a personal agent',
    text: 'Needs the first recipe. Put a model of your own into deploy/compose/.env, then run this again: the installation becomes a personal agent in the web interface.',
    file: 'docs/guide/install.md',
    heading: 'On one computer',
    block: 1,
    page: '/docs/guide/install/#on-one-computer',
    model: true,
  },
  {
    title: 'Let agents search the web',
    text: 'Needs the personal agent of the second recipe. Adds a search engine that runs on your computer and a tool server for it. The search needs no key.',
    file: 'docs/guide/web-search.md',
    heading: 'SearXNG, the default',
    block: 0,
    page: '/docs/guide/web-search/#searxng-the-default',
    model: true,
  },
]

/** The commands of a block of `sh` under a heading, as the guide has them. */
function block(root: string, file: string, heading: string, index: number): string {
  const text = readFileSync(join(root, file), 'utf8')
  const section = text.split(/^## /m).find((part) => part.startsWith(`${heading}\n`)) ?? ''
  const found = [...section.matchAll(/^```sh.*\n([^]*?)^```$/gm)][index]?.[1]
  if (!found) throw new Error(`${file}: no block ${index} of sh under "${heading}"`)
  return found.trimEnd()
}

export function readRecipes(root: string): Recipe[] {
  return recipes.map(({ file, heading, block: index, ...recipe }) => ({
    ...recipe,
    commands: block(root, file, heading, index),
  }))
}
