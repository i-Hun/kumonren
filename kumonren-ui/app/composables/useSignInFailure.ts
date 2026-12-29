import { t } from '../utils/i18n'

const failures = ['start_again', 'refused', 'disabled', 'waiting', 'no_answer']

export function useSignInFailure() {
  const route = useRoute()
  return computed(() => {
    const reason = route.query.signin
    return typeof reason === 'string' && failures.includes(reason)
      ? t(`shell.${reason}`)
      : undefined
  })
}
