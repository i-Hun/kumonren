const failures: Record<string, string> = {
  start_again: 'This sign-in is no longer valid. Please start again.',
  refused: 'Your company did not let you in.',
  disabled: 'An administrator has closed your access.',
  no_answer: 'Sign-in gives no answer now. Please try again soon.',
}

export function useSignInFailure() {
  const route = useRoute()
  return computed(() => {
    const reason = route.query.signin
    return typeof reason === 'string' && Object.hasOwn(failures, reason)
      ? failures[reason]
      : undefined
  })
}
