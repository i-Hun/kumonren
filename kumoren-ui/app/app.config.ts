// How the components of Nuxt UI look here: the rules are in DESIGN.md. Colors are
// not set in this file, see `nuxt.config.ts`.
export default defineAppConfig({
  ui: {
    alert: {
      slots: { root: 'p-3', title: 'text-base font-semibold', description: 'opacity-100' },
      compoundVariants: [{ color: 'error', variant: 'outline', class: { root: 'ring-error' } }],
    },
    badge: {
      defaultVariants: { color: 'neutral', variant: 'soft' },
    },
    button: {
      slots: { base: 'disabled:opacity-40 aria-disabled:opacity-40' },
      compoundVariants: [
        {
          color: 'error',
          variant: 'solid',
          // At 75% the white text on red falls below the 4.5:1 contrast it needs.
          class: 'hover:bg-error/90 active:bg-error/90',
        },
        { color: 'error', variant: 'outline', class: 'ring-error' },
      ],
    },
    chatPrompt: {
      slots: { root: 'before:hidden' },
      variants: { variant: { outline: { root: 'bg-default ring-accented' } } },
    },
    link: {
      base: 'underline underline-offset-4 hover:decoration-2',
      variants: { active: { true: 'text-default', false: 'text-default' } },
    },
    modal: {
      variants: { fullscreen: { false: { content: 'ring-inverted' } } },
    },
    navigationMenu: {
      slots: {
        link: 'min-h-10 gap-3 text-base font-normal before:rounded-none',
        linkLeadingIcon: 'size-4.5',
      },
      compoundVariants: [
        {
          variant: 'pill',
          active: true,
          class: {
            // A line at the edge and the weight mark the open page.
            link: 'font-semibold before:right-auto before:w-0.5 before:bg-primary',
          },
        },
      ],
    },
    select: {
      slots: { content: 'ring-accented' },
    },
    toast: {
      slots: { root: 'ring-inverted' },
    },
  },
})
