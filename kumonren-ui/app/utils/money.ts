import type { Cost } from '~/types/chat'
import { language, numberText, t } from './i18n'

function currency(locale: string) {
  return new Intl.NumberFormat(locale, {
    style: 'currency',
    currency: 'USD',
    minimumFractionDigits: 2,
    maximumFractionDigits: 6,
  })
}
const prices = { en: currency('en'), ru: currency('ru') }

/** Decimal strings keep the last microdollar even at the safe integer limit. */
export function dollars(micro: number): string {
  return prices[language()].format(`${micro}e-6` as Intl.StringNumericLiteral)
}

/** Held money is counted at its maximum: the price of that call is not known. */
export function costText(cost: Cost): string {
  const settled = dollars(cost.settled_micro)
  return cost.held_micro === 0
    ? settled
    : t('spend.held', { settled, held: dollars(cost.held_micro) })
}

/** Short, for a narrow column: the exact numbers are in the file. */
export function tokens(count: number): string {
  if (count < 1000) return numberText(count)
  const thousands = count < 999_950
  const amount = numberText(count / (thousands ? 1000 : 1_000_000), { maximumFractionDigits: 1 })
  return t(thousands ? 'spend.thousands' : 'spend.millions', { amount })
}

/** Format only the fraction: dividing the whole amount can lose a microdollar. */
export function dollarInput(micro: number | null): string {
  if (micro === null) return ''
  const fraction = numberText((micro % 1_000_000) / 1_000_000, {
    minimumFractionDigits: 2,
    maximumFractionDigits: 6,
  })
  return `${Math.floor(micro / 1_000_000)}${fraction.slice(1)}`
}

/** A draft keeps its decimal separator even when the person switches languages. */
export function parseDollars(text: string): number | null {
  const found = /^(\d+)(?:[.,](\d{1,6}))?$/.exec(text.trim())
  if (!found) return null
  const micro = Number(found[1]) * 1_000_000 + Number((found[2] ?? '').padEnd(6, '0'))
  return Number.isSafeInteger(micro) ? micro : null
}

/** A spending or key limit in microdollars, never rounded into range. */
export function microdollars(typed: string | number): number | undefined {
  const text = String(typed).trim()
  const micro = parseDollars(text.startsWith('.') || text.startsWith(',') ? `0${text}` : text)
  return micro !== null && micro >= 1 && micro <= 1_000_000_000_000 ? micro : undefined
}
