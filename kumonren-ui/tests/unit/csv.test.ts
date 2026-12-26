import { describe, expect, it } from 'vitest'
import { csv } from '../../app/utils/csv'

describe('csv', () => {
  it('quotes what would break a row', () => {
    expect(csv([['a, "b"', 'two\nlines', 1.5]])).toBe('"a, ""b""","two\nlines",1.5\r\n')
  })

  it('keeps a name from running as a formula', () => {
    expect(csv([['=1+1', '+a', '-a', '@a', 'a=b']])).toBe("'=1+1,'+a,'-a,'@a,a=b\r\n")
  })
})
