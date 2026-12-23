# RexCheck front end design

This is the design record for the current front end: what it is for, the references behind it, the token system, and the rules the views follow. The back end, the JSON API, and the freshness contract in [FRESHNESS.md](FRESHNESS.md) are unchanged by it.

## The brief

RexCheck answers one question for a trader or an agent: which pools have a health reading that is still current, and what does it say? The fact that sets RexCheck apart is that every reading expires. A score is a perishable thing, and a stale score must never look like a safe one.

So the design is built around time:

- The dashboard opens with one sentence, in very large type on a field of colour: how many pools have a current reading. The numbers in it change as readings expire, with no reload.
- Every current reading carries a shelf-life bar and a countdown that drains to zero at `expires_at`. When it hits zero the row turns stale in place.
- Stale and missing readings are shown with a pattern and a word as well as a colour, so the state never depends on colour alone.

## References

Awwwards blocks automated browsers, so its entries were found through its public listings and then each winning site was opened directly. Refero and Mobbin keep their screen libraries behind a login, so from them I used the public pattern pages and the products' own interfaces.

| Reference | What I took | What I left |
|---|---|---|
| [Shift5](https://shift5.io), Awwwards Site of the Day, 2 Mar 2026 | A flat, full-bleed field of one strong colour carrying the headline in huge type, next to a quiet status list. This became the signal band at the top of each page. | Their vermilion. In RexCheck vermilion means danger, so it can't also be the brand colour. |
| [Ethiack](https://ethiack.com), Awwwards Site of the Day, 12 Dec 2026 | Nothing visual; it's a counter-reference. A near-black screen with a green terminal is what most crypto and security dashboards default to, and it was the old RexCheck look too. | The whole look, on purpose. |
| [Refero](https://refero.design) | The most-asked research topics on its front page include "data tables with filters" and "empty states with create-first CTA". Its own app is search-first, with one field and a few suggestions under it. The token page follows that: the symbol field is the page, and the empty state shows what to type. | Its neutral grey and white palette. |
| [Mobbin](https://mobbin.com/explore/web) | The segmented control it uses for Mobile / Web / Sites, and its UI element taxonomy (accordion table, controls). The pool explorer tabs are a segmented control. | Card-grid browsing; RexCheck's main view is a table. |
| [Linear](https://linear.app) | Dense, quiet product chrome around a single loud area, and status shown as an icon plus a word. | Its near-black dark theme. |
| GitHub Status uptime bars and the [Dynatrace status and health pattern](https://developer.dynatrace.com/design/patterns/status-and-health/) | One status indicator per row, and states that are told apart by shape and text as well as hue. This shaped the pool map tiles: solid for current, hatched for stale, dotted outline for no data. | Uptime history; RexCheck shows only the current reading. |

## Skills used

These were installed as user-level Claude Code skills and applied while building:

- `frontend-design` from [anthropics/skills](https://github.com/anthropics/skills): the plan-then-critique process, the list of generic AI tells to avoid, and the rule to spend boldness in one place.
- `web-design-guidelines` from [vercel-labs/agent-skills](https://github.com/vercel-labs/agent-skills): the accessibility, focus, forms, motion, and theming checklist the views were reviewed against.
- `ui-ux-pro-max` from [nextlevelbuilder/ui-ux-pro-max-skill](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill): its priority order (accessibility, touch targets, then style) and its pre-delivery checklist.

## Tokens

### Colour

The brand colour is Signal, an ultramarine close to Yves Klein blue. Status colours are kept apart from it so a blue thing is never mistaken for a verdict.

| Token | Light | Dark | Use |
|---|---|---|---|
| Signal | `#1F2BDB` | `#3340FF` | The band, links, focus, the selected tab |
| Ground | `#ECEEF6` | `#0A0D2B` | Page background, a cool chalk and a deep navy |
| Sheet | `#FFFFFF` | `#12164A` | Panels |
| Ink | `#0D1240` | `#EEF0FF` | Text |
| Jade | `#14B886` | `#14B886` | SAFE fill |
| Saffron | `#F4B400` | `#F4B400` | WARNING fill |
| Vermilion | `#FF4B2B` | `#FF4B2B` | DANGER fill |
| Haze | `#8D93BD` | `#8D93BD` | STALE, always hatched |

Status text uses darker shades in light mode and lighter ones in dark mode, so it keeps 4.5:1 contrast on its surface. Both themes are defined once with CSS `light-dark()`. The page follows the system setting until the person picks a theme with the toggle; that choice is stored in a cookie, so the server renders the right theme and there is no flash.

### Type

- Archivo, a variable grotesque with a width axis. Headlines use it expanded (width 125) and heavy; body text uses it at normal width. Numbers use its tabular figures.
- IBM Plex Mono only for pool addresses, which really are machine strings.

Labels are sentence case. The only upper-case words are the status values themselves (SAFE, WARNING, DANGER, STALE, NO DATA), because they are data that the API and the tests share.

### Layout

```
┌ RexCheck   Pools  Tokens                                   [theme] ┐
├──────────────────────── signal band (full bleed) ──────────────────┤
│ 3 of 5 pools have a current reading.                               │
│ ███████████▒▒▒▒▒▓▓░░░░  safe 3  warning 0  danger 0  stale 1  …    │
├────────────────────────────────────────────────────────────────────┤
│ Pool map: one tile per pool, readout of the tile under the pointer │
├────────────────────────────────────────────────────────────────────┤
│ Pools  [Latest scans | Most liquid | Ethereum | Solana …]          │
│ pool · network · score · status + advice + flags · time left · …   │
└────────────────────────────────────────────────────────────────────┘
```

Content is left-aligned on a 12-column grid that collapses to one column below 768px, where the table becomes a stack of reading cards.

## Rules

- Spend boldness in one place: the band. Everything below it is quiet: flat sheets, no shadows, no gradients.
- A state is never told by colour alone: every reading has its status word, and stale and missing readings also have a pattern.
- Motion is functional only: the shelf-life bars drain, and a row that changes flashes once. Both stop under `prefers-reduced-motion`.
- Keyboard: a skip link, visible focus rings in Signal, arrow keys inside the tab list.
- The DOM contract the freshness controller and the tests rely on (`data-field`, `data-count`, `data-testid`, `data-pool-key`, element ids) is part of the design and must be kept.

## Alerts and the pool page

- An alert's severity uses the existing status shapes and tones: critical is the vermilion triangle, warning the saffron diamond. The word goes with it, so severity never depends on colour alone.
- The pool page reuses the token page's verdict band for the pool's current reading, so each page still has exactly one loud element.
- The history chart is three small multiples on one time axis (score, liquidity, price), because the three have different units. They are never one chart with two y-axes. Each is a single 2px Signal line with a light wash, with hairline grids and dashed, labelled thresholds at 50 and 80. One crosshair and tooltip read all three, and arrow keys step through the readings. A table of the same readings sits under the chart.
- Only alerts that stream in while a page is open flash. A page load does not flash its whole list.

## What a person sees, and what they don't

The pages are for someone deciding whether to trade, not for whoever operates RexCheck. So:

- Shown: pool name, network by its common name (Ethereum, not `eth`), score, status, advice (trade with caution, monitor closely, do not trade), risk flags in plain words, time left, 24-hour volume, liquidity, and a "Refresh delayed" tag when refreshes are failing.
- Not shown: raw pool addresses (the pool name links to the pool's own page, which links on to GeckoTerminal, where the address is; a pool with no name gets a short form such as `Pool 0x1a2b…9f3c`), the server clock, UTC expiry times for current readings (the countdown says it; screen readers still get the time), raw flag codes, raw refresh error text (kept as a hover title), the ingestion history log, and API endpoint paths. Agents use the API and its docs, not these pages.
- Tests find a pool by `data-pool-key` (network and address), never by printed text.

## December 2026: one design with the landing page

The showcase site (`showcase/site`) is now the app's landing page at `/`, and the live board moved to `/board`. The dashboard, token, pool and alert pages were restyled to follow the showcase's rules, so the product reads as one thing from the first scroll to the last table.

What carried over from the showcase:

- **Square edges.** Every radius is 2px. Pills, rounded cards and soft shadows are gone; hairlines do the separating.
- **Editorial sections, not boxed cards.** Sections run full width on the chalk ground, split by hairlines. Each heading follows the showcase's pattern: a numbered (`01`, `02` …), expanded, heavy headline on the left, with its one line and its action on the right.
- **The verdict is a filled word.** Status pills became the showcase's chips: SAFE, WARNING and DANGER in their colour with ink text, STALE as the hatch, NO DATA as an outline. Verdict colours still appear nowhere else.
- **Two typefaces, two jobs.** Archivo expanded and heavy for headlines, numerals and verdict words. IBM Plex Mono, small and uppercase, for labels, column heads, times and network tags, the way financial terminals and Linear's tables keep data apart from prose.
- **The shelf-life bar** is the showcase's 3px rule; stale turns it into the hatch.
- **Chrome.** A sticky header with the square mark that fills like a reading, plain text nav with an underline for the current page, and one primary action (Check a token). Buttons fill from the bottom on hover. The footer is the showcase's ink field, with the wordmark half drained.
- **Underlined tabs** replaced the segmented control in the pool explorer.

References for this pass: the showcase itself; Linear's 2024 and 2025 interface refreshes ("structure should be felt, not seen": fewer, quieter dividers and a main area that outranks the chrome); and the Swiss or International Typographic Style (a grid, left-aligned ragged text, hierarchy from size and weight rather than decoration).

Before and after screenshots are in [docs/redesign](redesign/).
