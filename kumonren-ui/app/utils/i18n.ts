import type { Composer } from 'vue-i18n'

export type Language = 'en' | 'ru'

export function browserLanguage(preferences = navigator.languages): Language {
  for (const tag of preferences) {
    const base = tag.toLowerCase().split('-')[0]
    if (base === 'ru' || base === 'en') return base
  }
  return 'en'
}

// The SPA has one composer. Helpers outside setup read the same reactive locale
// as templates, including when called from async actions or Pinia stores.
type Translator = Pick<Composer, 'locale' | 't' | 'te'>
let composer: Translator

export function hasMessage(key: string): boolean {
  return composer.te(key, 'en')
}

export function installCatalogs(target: Translator & Pick<Composer, 'mergeLocaleMessage'>) {
  const catalogs = import.meta.glob<Record<string, Record<string, string>>>(
    '../../i18n/locales/*/*.json',
    { eager: true, import: 'default' },
  )
  for (const [path, messages] of Object.entries(catalogs)) {
    target.mergeLocaleMessage(path.split('/').at(-2)!, messages)
  }
  composer = target
}

export function language(): Language {
  return composer.locale.value === 'ru' ? 'ru' : 'en'
}

export function t(key: string, params?: Record<string, unknown>, count?: number): string {
  if (count !== undefined) return composer.t(key, params ?? {}, count)
  return params ? composer.t(key, params) : composer.t(key)
}

export function numberText(n: number, options?: Intl.NumberFormatOptions): string {
  return n.toLocaleString(language(), options)
}
