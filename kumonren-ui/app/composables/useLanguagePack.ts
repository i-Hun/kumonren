const prefix = 'kumonren:language-pack:'

interface InstalledPack {
  locale: string
  name: string
  owners: Set<string>
}

export function useLanguagePack() {
  return useState<InstalledPack | null>('language-pack', () => null)
}

// Drop choices for all scopes when a pack goes away or its locale changes.
export function rememberedPackOwners(locale?: string): Set<string> {
  const owners = new Set<string>()
  try {
    for (let i = localStorage.length - 1; i >= 0; i--) {
      const key = localStorage.key(i)
      if (!key?.startsWith(prefix)) continue
      if (locale && localStorage.getItem(key) === locale) owners.add(key.slice(prefix.length))
      else localStorage.removeItem(key)
    }
  } catch {
    // The interface still works if this browser blocks local storage.
  }
  return owners
}

export function rememberPackChoice(pack: InstalledPack, owner: string, selected: boolean) {
  if (selected) pack.owners.add(owner)
  else pack.owners.delete(owner)
  try {
    if (selected) localStorage.setItem(prefix + owner, pack.locale)
    else localStorage.removeItem(prefix + owner)
  } catch {
    // Keep the choice in the current SPA if it cannot be kept across reloads.
  }
}
