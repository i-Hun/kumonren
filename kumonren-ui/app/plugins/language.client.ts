import { browserLanguage, installCatalogs } from '~/utils/i18n'

export default defineNuxtPlugin({
  dependsOn: ['i18n:plugin:route-locale-detect'],
  setup({ $i18n }) {
    installCatalogs($i18n)
    $i18n.locale.value = browserLanguage()
  },
})
