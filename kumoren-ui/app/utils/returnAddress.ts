const key = 'kumoren-return'

/** Keeps the page over the sign-in of a company, which leaves this application. */
export function keepReturnAddress(address: string) {
  sessionStorage.setItem(key, address)
}

/** Works once. */
export function takeReturnAddress(): string | null {
  const address = sessionStorage.getItem(key)
  sessionStorage.removeItem(key)
  return address
}
