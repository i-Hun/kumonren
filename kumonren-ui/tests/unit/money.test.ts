import { expect, it } from 'vitest'
import { createI18n } from 'vue-i18n'
import { installCatalogs } from '../../app/utils/i18n'
import { microdollars } from '../../app/utils/money'

const { global } = createI18n({ legacy: false, locale: 'en' })
installCatalogs(global)

it.each(['ru', 'en'] as const)(
  'reads numeric and typed limits down to the last microdollar in %s',
  (locale) => {
    global.locale.value = locale
    expect(microdollars(1.500001)).toBe(1_500_001)
    expect(microdollars(0.000001)).toBe(1)
    expect(microdollars('0,000001')).toBe(1)
    expect(microdollars('999999.999999')).toBe(999_999_999_999)
    expect(microdollars('999999,999999')).toBe(999_999_999_999)
    expect(microdollars(1_000_000)).toBe(1_000_000_000_000)
  },
)

it('allows a fractional limit without a leading zero', () => {
  expect(microdollars('.5')).toBe(500_000)
  expect(microdollars(',000001')).toBe(1)
})

it.each([
  '',
  ' ',
  -1,
  0,
  NaN,
  Infinity,
  '1,2.3',
  '0.0000009',
  1.0000001,
  '1,0000001',
  1_000_000.000001,
])('does not send an invalid limit or round it into range: %s', (value) => {
  expect(microdollars(value)).toBeUndefined()
})
