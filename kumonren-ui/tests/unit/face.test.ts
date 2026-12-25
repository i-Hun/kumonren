import { describe, expect, it } from 'vitest'
import { face } from '../../app/utils/face'

describe('the mark of a name', () => {
  it.each([
    ['Personal agent', 'PA'],
    ['Mara Lindholm', 'ML'],
    ['Team front-desk', 'FD'],
    ['Team ops', 'OP'],
    ['Team workshop two', 'WT'],
    ['Анна Петрова', 'АП'],
    ['ines', 'IN'],
    ['', ''],
    ['  -  ', ''],
  ])('writes %j as %j', (name, letters) => {
    expect(face(name).letters).toBe(letters)
  })

  it('gives a name always the same hue, of the fixed ones', () => {
    const names = Array.from({ length: 200 }, (_, at) => `Name ${at}`)
    const hues = names.map((name) => face(name).hue)
    expect(hues).toEqual(names.map((name) => face(name).hue))
    expect(new Set(hues)).toEqual(new Set([0, 1, 2, 3, 4, 5, 6, 7]))
    expect(Number.isInteger(face('').hue)).toBe(true)
  })
})
