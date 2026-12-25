# How the web UI is drawn

Read this before you add a page or a component to `kumoren-ui`. The values live in
[`main.css`](kumoren-ui/app/assets/css/main.css), the looks of Nuxt UI components in
[`app.config.ts`](kumoren-ui/app/app.config.ts). `tests/unit/design.test.ts` fails when
they and this document differ. Why the UI is built with Nuxt UI is in
[ADR-0036](docs/adr/0036-web-ui-vue-nuxt-pinia.md).

## The idea

Black ink on white paper. Size, weight and empty space say what matters; thin lines say
what belongs together. There is one color, red, and it means that a person has to look.

Solid ink means "press here": the main button and nothing else is filled with it.

## Color

| Role | Token | Light | Dark |
| --- | --- | --- | --- |
| Page | `--ui-bg` | `#ffffff` | `#0a0a0a` |
| Quiet ground: code, a message of the person, a status | `--ui-bg-elevated` | `#f2f2f2` | `#1c1c1c` |
| Ground under the pointer | `--ui-bg-accented` | `#e5e5e5` | `#2b2b2b` |
| Ink: text, links, the main button, the line of a section | `--ui-text` | `#0a0a0a` | `#f5f5f5` |
| Text that explains | `--ui-text-muted` | `#595959` | `#a3a3a3` |
| Text on solid ink or solid red | `--ui-text-inverted` | `#ffffff` | `#0a0a0a` |
| Line between rows | `--ui-border` | `#d9d9d9` | `#333333` |
| Edge of a field or a second button | `--ui-border-accented` | `#767676` | `#808080` |
| Signal | `--ui-error` | `#c40d1f` | `#ff7a70` |

Grays have no tint. The dark theme has the same roles, not another design. In Nuxt UI
`secondary`, `success`, `info` and `warning` are ink too, so no component brings a color.

Red is for three things only:

- something failed: `ErrorNote`;
- the agent waits for this person: `AskingPanel`, and the hand in `StatusLine`;
- a button whose effect cannot be taken back, such as `Revoke`: `color="error"`.

Red never stands alone: an icon and words, or the word on the button, say the same.

## Type

One family, Golos, served by the hub. Code and identifiers use `font-mono`.

| Class | Size | Weight | For |
| --- | --- | --- | --- |
| `text-2xl` | 32 px | 800 | the one name on a page: its title, the first question, Kumoren at sign-in |
| `text-lg` | 20 px | 600 | the heading of a section or of a question |
| `text-base` | 16 px | 400 or 600 | text, menu, names in a list |
| `text-sm` | 14 px | 400 or 600 | notes, buttons, code |

No other size and no other weight. Running text of the agent is at most `max-w-prose` wide.

## Space

Steps of 4 px, halved to 2 where a row is tight. Inside a group 8 (`gap-2`), between the parts of a section 16 (`space-y-4`),
between sections 40 (`space-y-10`). Rows of a list get 10 or 16 above and below. There is
more space above a heading than below it.

Every page is one column, `max-w-column` (736 px), beside a menu of `max-w-menu` (272 px).

## Corners, lines, depth

- Corners come from `--ui-radius` (2 px): use `rounded-md`, 3 px. Only a dot is round.
- A section begins with a line of ink, `border-inverted`. Rows are divided by
  `border-default`. A box around a group is not needed.
- Nothing casts a shadow. A dialog and an open list have an edge instead.

## States

| State | Look |
| --- | --- |
| Pointer over | a gray ground; the line of a link gets thicker |
| Keyboard focus | an outline of ink, 2 px wide, from `main.css`; never remove it |
| Chosen | weight 600 and a line of ink at the edge of the menu |
| Off | 40 % of the opacity for a button, 75 % for a field |
| Busy | `loading` of the button; the pulsing dot in `StatusLine` |
| Loading | the word "Loading…" in muted text |
| Empty | one sentence that says what is not there |
| Failed | `ErrorNote`: what happened and what to do |

Movement only shows a change of state and takes at most 200 ms. The spinner of a busy button
and the dot run as long as the work does; the dot stands still for `prefers-reduced-motion`.

## Components

Take one from Nuxt UI first. Change its look in `app.config.ts`, not on a page.

- `ScrollPage`: a page with its name and column. `PageFrame`: the frame around a conversation.
- `PageSection`: a part of a page with a line and a heading.
- `ErrorNote`: every error; `quiet` when it was there before the page opened. Red text with the
  same icon stands in for it in `SkillFindings`, a list, and in `people.vue`, which moves the
  focus to it. `AskingPanel`: every question to the person.
- `BrandMark`: the dragon as a nine; `large` from 48 px up. It has the color of the text.
- `UButton`: solid for the one main action of a form or a decision; `color="neutral"
  variant="outline"` for the others; `color="error" variant="outline"` for one that
  cannot be taken back, solid red only to confirm it.
- `UBadge`: a state as a word on gray, without an edge, so that it does not look like a button.
- `ULink`: always underlined. Icons: Lucide, 16 to 22 px.

## Not allowed

- A color, size, corner or shadow written on a page: hex values, `text-[13px]`, `text-red-500`.
- Red for decoration, for a number or for a refusal that harms nobody.
- Color as the only sign of anything.
- Gradients, tinted panels, cards in cards, a small label above a heading.
- Inline styles, and fonts, icons or scripts from another origin: the content security policy
  refuses them.
- Contrast below WCAG 2.2 AA: 4.5 for text, 3 for edges, icons and focus.
