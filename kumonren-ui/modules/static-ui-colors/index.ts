import { addTemplate, defineNuxtModule } from 'nuxt/kit'
import { colorVariables } from './colorVariables'

// The content security policy refuses the `<style>` element that Nuxt UI makes for
// its colors. This module drops that plugin and writes the same CSS at build time.
export default defineNuxtModule({
  meta: { name: 'static-ui-colors' },
  setup(_options, nuxt) {
    addTemplate({
      filename: 'ui-static-colors.css',
      write: true,
      getContents: () => {
        const ui = nuxt.options.appConfig.ui as { colors: Record<string, string> }
        return colorVariables(ui.colors)
      },
    })
    nuxt.hook('app:resolve', (app) => {
      const kept = app.plugins.filter(
        (plugin) => !/@nuxt\/ui\/.*\/plugins\/colors(\.js)?$/.test(plugin.src),
      )
      // A renamed plugin would come back unnoticed and break the pages.
      if (kept.length === app.plugins.length) {
        throw new Error('The color plugin of Nuxt UI is not where it was')
      }
      app.plugins = kept
    })
  },
})
