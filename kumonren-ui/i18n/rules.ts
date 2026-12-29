const categories = new Intl.PluralRules('ru')

export const pluralRules = {
  en: (n: number) => (n === 1 ? 0 : 1),
  ru: (n: number) => {
    const form = categories.select(n)
    return form === 'one' ? 0 : form === 'few' ? 1 : 2
  },
}
