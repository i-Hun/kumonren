import type { Cost } from '~/types/chat'

/** Exact: a price is never rounded, only zeros at its end are left out. */
export function dollars(micro: number): string {
  const digits = String(micro % 1_000_000).padStart(6, '0')
  const short = digits.replace(/0+$/, '').padEnd(2, '0')
  return `$${Math.floor(micro / 1_000_000)}.${short}`
}

/** Held money is counted at its maximum: the price of that call is not known. */
export function costText(cost: Cost): string {
  const settled = dollars(cost.settled_micro)
  return cost.held_micro === 0 ? settled : `${settled} + ${dollars(cost.held_micro)} held`
}

/** What the person typed in dollars, or nothing when it is no limit. */
export function microdollars(typed: string): number | undefined {
  const micro = Math.round(Number(typed) * 1_000_000)
  return micro >= 1 && micro <= 1_000_000_000_000 ? micro : undefined
}
