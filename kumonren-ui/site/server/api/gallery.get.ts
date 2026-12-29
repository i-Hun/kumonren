import { readAgents } from '../../content/agents'
import { readRecipes } from '../../content/recipes'

export default defineEventHandler(() => {
  const { repositoryRoot } = useRuntimeConfig()
  return { agents: readAgents(repositoryRoot), recipes: readRecipes(repositoryRoot) }
})
