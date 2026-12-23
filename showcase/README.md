# RexCheck showcase site

A one-page marketing site for RexCheck. It is built around the product's core idea: every reading expires. The site is separate from the Rails app and is plain static files (Vite and vanilla TypeScript, with no framework and no requests to other origins).

Preview: https://rexcheck.kaizhe.dev (noindex).

## Run it

```sh
cd showcase/site
pnpm install
pnpm dev          # http://localhost:5180
```

Add `?noloader` to skip the loader. When the site runs on localhost, it also shows "Open the live board" links to the Rails dashboard at http://localhost:3000. Start the dashboard from the repo root first (see [RUNNING.md](../RUNNING.md)). On any other host, those links are hidden, and the page links to RUNNING.md instead.

`pnpm build` writes static files to `site/dist/`. `pnpm run build:app` builds the same page as the Rails app's landing page instead: assets under `/landing/`, written to `public/landing/`, with the "Live board" links pointing at `/board`. Rails serves it at `/` (`LandingController`), and the Docker image and CI run this build. The current preview deploys them as a Cloudflare Worker with `pnpm exec wrangler deploy` (`wrangler.jsonc`), but any static host works.

## What's on the page

| Section | What it shows |
|---|---|
| Hero | One reading draining over its 180-second shelf life, going stale, then replaced |
| Board | Eight networks as a hairline dial; each mark is a pool that flares on a new reading and cools to stale |
| One number, one word | Drag the score from 0 to 100 to see the band, the advice and the flags behind it |
| Token | `analyze_token`-shaped results: coverage, eligible vs. excluded pools, min/avg/max of current readings |
| Alerts | An illustrative rug replayed reading by reading through the real alert rules (`config/alert_rules.yml`), with the cooldown, a minimum severity, and the alert as a Telegram message or a signed webhook |
| Check a pool | A simulated lookup ending in a live countdown, plus a copyable MCP config |

Every product fact on the page comes from this repo:
- the 180 s TTL
- the score bands and flags
- the eight networks
- the MCP tool names
- the 2.8 ms average inference
- the four alert rules, their thresholds and the 30-minute cooldown

Pools and dollar figures in the demos are illustrative, and the page says so. No accuracy figure is printed: `feature_schema.json` reports a PR-AUC of 0.99999, which is worth checking for label leakage before anyone quotes it.

## Source

- `site/index.html` holds all the copy. Scripts only animate it.
- In `site/src/`, each section has its own CSS and TS file. `tokens.css` holds the design tokens, and `board.ts` draws the network dial on a 2D canvas, with an SVG poster when canvas is unavailable or reduced motion is on. `alerts.ts` ports `Alerts::Detector` and the cooldown in `Alerts::Recorder`, so every alert in that demo comes out of the rules.
- `DIRECTIONS.md` and `directions/` contain the three directions explored first, each as a standalone motion study. Direction A was built, with C's network idea.
- `BRIEF.md` lists the sections, the actions and the stack.
