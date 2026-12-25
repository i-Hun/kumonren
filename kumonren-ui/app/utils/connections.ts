const results: Record<string, { good: boolean; text: string }> = {
  connected: { good: true, text: 'Connected.' },
  attempt_refused: { good: false, text: 'This sign-in is over. Connect again.' },
  provider_refused: { good: false, text: 'The service did not allow it. Connect again.' },
  provider_silent: { good: false, text: 'The service did not answer. Connect again.' },
  try_again: { good: false, text: 'The hub is busy. Connect again.' },
  failed: {
    good: false,
    text: 'The settings of this service are wrong. Tell whoever runs Kumonren.',
  },
}

/** What to tell the person after the way back from a provider. Only known words of
 * the address are shown. */
export function connectionEnded(result: unknown): { good: boolean; text: string } | undefined {
  return typeof result === 'string' && Object.hasOwn(results, result) ? results[result] : undefined
}
