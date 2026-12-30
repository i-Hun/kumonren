import type { RouteLocationNormalizedLoaded } from 'vue-router'
import type { WikiSettings } from '~/composables/useWiki'

export function teamPath(team: string, destination?: string): string {
  return `/teams/${encodeURIComponent(team)}${destination ? `/${destination}` : ''}`
}

export function teamAvailability(
  team: string,
  spendTeams: readonly string[] | undefined,
  settings: Pick<WikiSettings, 'installation' | 'teams'> | undefined,
) {
  const wiki = settings?.teams.find((one) => one.team === team)
  return {
    spend: spendTeams?.includes(team) === true,
    wiki: settings?.installation.enabled === true && wiki?.enabled === true,
    wikiSettings:
      settings?.installation.may_change === true ||
      (settings?.installation.enabled === true && wiki?.may_change === true),
  }
}

export function teamWikiSettingsPath(team: string): string {
  return `/wiki?team=${encodeURIComponent(team)}#wiki-switches`
}

/** Path parameters win; legacy skill links put their owner in `scope`. */
export function explicitTeam(
  route: Pick<RouteLocationNormalizedLoaded, 'params' | 'query' | 'path'>,
): string | undefined {
  if (/^\/(teams|t)\//.test(route.path)) {
    const team = route.params.team
    if (typeof team === 'string' && team) return team
  }
  if (/^\/(?:agents|skills)\/|^\/skill-curator$/.test(route.path)) {
    const scope = route.query.scope
    if (typeof scope === 'string' && scope.startsWith('team/')) return scope.slice(5) || undefined
  }
  const team = route.query.team
  return typeof team === 'string' && team ? team : undefined
}

export function teamMarkIcon(mark: string): string {
  switch (mark) {
    case 'compass':
      return 'i-lucide-compass'
    case 'flask-conical':
      return 'i-lucide-flask-conical'
    case 'layers':
      return 'i-lucide-layers'
    case 'rocket':
      return 'i-lucide-rocket'
    case 'shield':
      return 'i-lucide-shield'
    default:
      return 'i-lucide-users'
  }
}

export function rememberedTeam(person: string): string | undefined {
  try {
    return localStorage.getItem(`kumonren-space:${person}`) ?? undefined
  } catch {
    // Navigation still works when the browser blocks local storage.
    return undefined
  }
}

export function rememberTeam(person: string, team?: string) {
  try {
    const key = `kumonren-space:${person}`
    if (team === undefined) localStorage.removeItem(key)
    else localStorage.setItem(key, team)
  } catch {
    // Navigation still works when the browser blocks local storage.
  }
}
