const key = 'kumonren-return'

/** Keeps the page over the sign-in of a company, which leaves this application. */
export function keepReturnAddress(address: string) {
  sessionStorage.setItem(key, address)
}

/** The hub may send us through several account providers before we reach home. */
export function takeReturnAddress(path: string): string | null {
  if (path === '/accounts') return null
  const address = sessionStorage.getItem(key)
  sessionStorage.removeItem(key)
  // Only a local route, never a host (including a backslash in place of a slash).
  if (path !== '/' || !address || !/^\/(?![/\\])\S*$/.test(address)) return null
  return address
}
