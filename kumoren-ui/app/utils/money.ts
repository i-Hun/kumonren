/** Microdollars, as the hub counts them, in dollars. A small sum keeps its digits. */
export function dollars(micro: number): string {
  const digits = micro > 0 && micro < 10_000 ? 6 : 2
  return `$${(micro / 1_000_000).toFixed(digits)}`
}

/** What the person typed, in microdollars, or nothing when it is no limit. */
export function microdollars(typed: string): number | undefined {
  const micro = Math.round(Number(typed) * 1_000_000)
  return micro >= 1 && micro <= 1_000_000_000_000 ? micro : undefined
}
