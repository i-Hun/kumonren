// How the components of Nuxt UI look here: the rules are in DESIGN.md. Colors are
// not set in this file, see `nuxt.config.ts`.
export default defineAppConfig({
  ui: {
    alert: {
      slots: { root: 'p-3', title: 'text-base font-semibold', description: 'opacity-100' },
      compoundVariants: [
        {
          color: 'error',
          variant: 'outline',
          class: { root: 'rounded-xl ring-error/50', title: 'text-error' },
        },
      ],
    },
    badge: {
      defaultVariants: { color: 'neutral', variant: 'soft' },
    },
    card: {
      slots: { body: 'p-3 sm:p-3' },
    },
    button: {
      slots: { base: 'font-medium disabled:opacity-45 aria-disabled:opacity-45' },
      compoundVariants: [
        {
          color: 'primary',
          variant: 'solid',
          class:
            'ring ring-inset ring-(--lead-edge) hover:bg-(--lead-hover) active:bg-(--lead-hover) disabled:bg-(--lead) aria-disabled:bg-(--lead)',
        },
        {
          color: 'neutral',
          variant: 'outline',
          class: 'ring-default bg-default hover:bg-elevated',
        },
        { color: 'neutral', variant: 'ghost', class: 'hover:bg-elevated active:bg-elevated' },
        {
          color: 'error',
          variant: 'solid',
          // At 75% the text on red falls below the 4.5:1 contrast it needs.
          class: 'text-(--error-on) hover:bg-error/90 active:bg-error/90',
        },
        { color: 'error', variant: 'outline', class: 'ring-error' },
      ],
    },
    // At the radius of a button the small square would look like a radio button.
    checkbox: {
      slots: { base: 'rounded-xs' },
      // `--lead` of a pale main color can hardly be seen on the sheet; its ink can.
      variants: { color: { primary: { indicator: 'bg-lead text-(--ui-bg)' } } },
    },
    radioGroup: {
      variants: { color: { primary: { indicator: 'bg-lead' } } },
    },
    chatPrompt: {
      slots: { root: 'before:hidden' },
      variants: {
        variant: {
          outline: { root: 'rounded-xl bg-default ring-accented has-[textarea:focus]:ring-lead' },
        },
      },
    },
    link: {
      base: 'underline underline-offset-3 hover:decoration-2',
      variants: { active: { true: 'text-lead', false: 'text-lead' } },
    },
    modal: {
      variants: { fullscreen: { false: { content: 'shadow-none ring ring-default' } } },
    },
    select: {
      slots: { content: 'shadow-none ring ring-accented' },
    },
    dropdownMenu: {
      slots: { content: 'shadow-none ring ring-accented' },
    },
    slideover: {
      slots: { overlay: 'bg-black/40', content: 'divide-none bg-desk shadow-none ring-0' },
    },
    toast: {
      slots: { root: 'ring-inverted' },
    },
  },
})
