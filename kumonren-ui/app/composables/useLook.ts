import { readColor, writeColor } from '~/utils/look'

/** The main color of this person. A change is saved. */
export function useLook() {
  const color = useState('main-color', readColor)
  return computed({
    get: () => color.value,
    set: (value) => {
      color.value = value
      writeColor(value)
    },
  })
}
