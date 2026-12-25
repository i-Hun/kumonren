# How the web UI is drawn

Read this before you change `kumoren-ui`. The shades of the main color
are computed in [`palette.ts`](kumoren-ui/app/utils/palette.ts), sizes and fixed colors live
in [`main.css`](kumoren-ui/app/assets/css/main.css), the looks of Nuxt UI components in
[`app.config.ts`](kumoren-ui/app/app.config.ts). `tests/unit/design.test.ts` compares them
with this document. Why Nuxt UI: [ADR-0036](docs/adr/0036-web-ui-vue-nuxt-pinia.md).

## The idea

A white sheet on a lightly tinted desk, thin lines, dense rows, round marks of agents and
people. The menu lies on the desk, the work on the sheet.

The person chooses one main color on the page Appearance, and everything follows. It means "press here", "you are here" and "the agent works". Red is not
part of the choice: it means that a person has to look.

## Color

The values for the default main color, `#1a5fe0`:

| Role | Token | Light | Dark |
| --- | --- | --- | --- |
| Filled button | `--lead` | `#1a5fe0` | `#6a9efe` |
| Text on it | `--lead-on` | `#ffffff` | `#09152c` |
| Links, icons, the line of a chosen row, focus | `--lead-ink` | `#1a5fe0` | `#6a9efe` |
| Chosen row | `--selected` | `#e8f0fc` | `#202b3f` |
| Desk | `--desk` | `#edf1f7` | `#0d0f13` |
| Sheet | `--ui-bg` | `#ffffff` | `#171a1e` |
| Pointer, code, head of a group | `--ui-bg-elevated` | `#f2f5fa` | `#1f2227` |
| Names and headings | `--ui-text-highlighted` | `#13161b` | `#f5f7f9` |
| Text | `--ui-text` | `#393d45` | `#dbdee3` |
| Notes | `--ui-text-muted` | `#5a5f69` | `#a3a8b1` |
| Line between rows | `--ui-border` | `#e0e3e9` | `#2b2e33` |
| Edge of a field | `--ui-border-accented` | `#82878f` | `#73777f` |

On a page they are `text-lead`, `bg-lead`, `border-lead` (all three are `--lead-ink`),
`bg-selected`, `bg-desk`, and the names of Nuxt UI such as `text-muted`. `palette.ts` moves the
lightness until the contrast is enough, so any main color works, also almost white. They are set with
`style.setProperty`, which the content security policy allows, before the first page is drawn.

The signal, `--ui-error`, is `#c8102e` in the light theme and `#ff8078` in the dark one. It is
for three things only:

- something failed: `ErrorNote`, a failed state;
- something waits for this person: `AskingPanel`, the hand in `StatusLine`, a blocked task;
- a button whose effect cannot be taken back, such as `Revoke`: `color="error"`.

An icon and words, or the word on the button, always say the same: the main color may be red
too. A refusal, such as `Deny`, is a neutral button. The one exception is the last button of
the dialog that shuts a person out.

## Type

IBM Plex Sans, served by the hub. Code and identifiers use `font-mono`, IBM Plex Mono.

| Class | Size | Weight | For |
| --- | --- | --- | --- |
| `text-3xl` | 28 px | 700 | the name of a page, the first question, the sign-in |
| `text-2xl` | 24 px | 700 | the name of a conversation, a board or a task |
| `text-xl` | 21 px | 600 | the name of the product in the menu |
| `text-lg` | 18 px | 600 | a section, a question of the agent |
| `text-base` | 15 px | 400, 500 or 600 | text, menu |
| `text-sm` | 14 px | 400, 500 or 600 | rows of a list, notes, buttons |
| `text-xs` | 13 px | 400 or 600 | code, the letters of a mark |

Running text: at most `max-w-prose` wide.

## Space

Steps of 4 px, halved where a row is tight. Rows get 8 or 10 above and below, the parts of a
section 12 to 16, sections 36. The sheet has 32 at its sides, 16 on a phone.

Content stands at the left: `max-w-column` (800 px) for a page, `max-w-talk`
(720 px) for a conversation. The menu is `w-menu` (280 px), the list beside a conversation
`w-list` (352 px).

## Corners, lines, depth

- `--ui-radius` (6 px) gives `rounded-md` to buttons and fields, `rounded-lg` to choices and
  `rounded-xl` to the sheet, the message box and a request. Marks are round.
- Rows are divided by `border-default`.
- Nothing casts a shadow. A dialog and an open list have an edge.

## States

| State | Look |
| --- | --- |
| Pointer over | `bg-elevated` |
| Keyboard focus | an outline of `--lead-ink`, 2 px; never remove it |
| Chosen | `bg-selected` and a line of `bg-lead`, 3 px, at the left |
| Open page in the menu | a sheet of its own, the icon in `text-lead` |
| Works | the turning circle in `text-lead` |
| Waits for the person | the red hand and words |
| Off | 45 % of the opacity |
| Loading | "Loading…" in muted text |

With `prefers-reduced-motion` nothing turns.

## Components

Take one from Nuxt UI first. Change its look in `app.config.ts`, not on a page.

- `ScrollPage`: a page with its name. `PageSection`: a part of it with a heading.
- `FaceMark`: the round mark of an agent or a person. Its name decides its color.
- `ErrorNote`: every error; `quiet` when it was there before the page opened.
- `AskingPanel`: every request to the person. `StatusLine`: what the agent does now.
- `BrandMark`: the dragon as a nine; `large` from 48 px up.
- `UButton`: solid for the one main action, `color="neutral" variant="outline"` for others.
- `ULink`: always underlined. Icons: Lucide.

## Not allowed

- A color, size, corner or shadow written on a page: hex values, `text-[13px]`, `text-red-500`.
- Color as the only sign of anything.
- Gradients, large fills of the main color, cards in cards, a label above a heading.
- Inline styles in markup, and fonts, icons or scripts from another origin.
- Contrast below WCAG 2.2 AA: 4.5 for text, 3 for fields, icons and focus.
