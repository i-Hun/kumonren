import { colorKey, readColor } from '~/utils/look'
import { palette } from '~/utils/palette'

export default defineNuxtPlugin(() => {
  const color = useLook()
  const mode = useColorMode()
  // Through CSSOM: the content security policy refuses a style element or attribute.
  watch(
    [color, () => mode.value],
    ([main, theme]) => {
      const { style } = document.documentElement
      for (const [name, value] of Object.entries(palette(main, theme === 'dark'))) {
        style.setProperty(name, value)
      }
    },
    { immediate: true, flush: 'sync' },
  )
  // The other tabs follow. What they have saved is not written back.
  const kept = useState<string>('main-color')
  window.addEventListener('storage', ({ key }: StorageEvent) => {
    if (key === colorKey || key === null) kept.value = readColor()
  })
})
