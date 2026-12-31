import type { components, paths } from '~/types/api'
import { t } from './i18n'
import { problemText, type Failure } from './outcome'

export type SignInProvider = components['schemas']['SignInProvider']
export type DirectorySettings = components['schemas']['DirectorySettings']
export type SignInSettings =
  paths['/api/v1/sign-in-settings']['get']['responses'][200]['content']['application/json']

/** One entry a line; empty lines say nothing. */
export const entries = (text: string) =>
  text
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line !== '')

/** A refused field by the name that stands beside it. */
export function signInProblem(failure: Omit<Failure, 'ok'>): string {
  const names: Record<string, string> = {
    name: t('signIn.name'),
    label: t('signIn.label'),
    issuer: t('signIn.issuer'),
    client_id: t('signIn.clientId'),
    client_secret: t('signIn.clientSecret'),
    scopes: t('signIn.scopes'),
    params: t('signIn.params'),
    required_claim: t('signIn.requiredClaim'),
    claim: t('signIn.claim'),
    role_groups: t('signIn.roleGroups'),
    allowed_groups: t('signIn.allowedGroups'),
  }
  const field = failure.field && names[failure.field]
  return field ? t('errors.field', { field }) : problemText(failure)
}

/** Why nobody can sign in with this provider now, or nothing. */
export function signInState(provider: SignInProvider): string | undefined {
  if (provider.state === 'in_environment') return t('signIn.inEnvironment')
  if (provider.state === 'key_closed') return t('errors.key_closed')
  if (provider.state === 'invalid')
    return signInProblem({
      code: 'invalid',
      status: 422,
      ...(provider.field !== null && { field: provider.field }),
    })
}
