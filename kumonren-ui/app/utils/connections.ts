import { t } from './i18n'

/** What to tell the person after the way back from a provider. Only known words of
 * the address are shown. */
export function connectionEnded(result: unknown): { good: boolean; text: string } | undefined {
  switch (result) {
    case 'connected':
      return { good: true, text: t('admin.connected') }
    case 'attempt_refused':
      return { good: false, text: t('admin.attemptRefused') }
    case 'provider_refused':
      return { good: false, text: t('admin.providerRefused') }
    case 'provider_silent':
      return { good: false, text: t('admin.providerSilent') }
    case 'try_again':
      return { good: false, text: t('admin.hubBusy') }
    case 'failed':
      return { good: false, text: t('admin.wrongServiceSettings') }
    default:
      return undefined
  }
}
