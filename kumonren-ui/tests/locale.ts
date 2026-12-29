import { createI18n } from 'vue-i18n'
import { installCatalogs } from '../app/utils/i18n'
import { pluralRules } from '../i18n/rules'

installCatalogs(
  createI18n({ legacy: false, locale: 'en', fallbackLocale: 'en', pluralRules }).global,
)
