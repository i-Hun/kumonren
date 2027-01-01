import { rememberedPackOwners, useLanguagePack } from '~/composables/useLanguagePack'
import { installCatalogs } from '~/utils/i18n'
import { fetchLanguagePack } from '~/utils/languagePack'

export default defineNuxtPlugin({
  dependsOn: ['i18n:plugin:route-locale-detect'],
  async setup({ $i18n }) {
    installCatalogs($i18n)
    const available = useLanguagePack()
    const pack = await fetchLanguagePack(
      useRuntimeConfig().app.baseURL,
      $i18n.getLocaleMessage('en'),
    )
    available.value = null
    // The choices wait for a load that can read the pack.
    if (pack === undefined) return
    const owners = rememberedPackOwners(pack?.locale)
    if (pack) $i18n.setLocaleMessage(pack.locale, pack.messages)
    available.value = pack ? { locale: pack.locale, name: pack.name, owners } : null
  },
})
