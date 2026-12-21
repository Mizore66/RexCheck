# RexCheck showcase · Brief

21 December 2026 · The owner chose **A · Shelf Life** and asked to bring in C's idea of a network of pools, redrawn in A's style: "A's style and aesthetic is a lot nicer, cook into that direction and refine it to look more tasteful." Runs locally; deployment comes later.

Product facts, selling points and the accuracy caveat are in [DIRECTIONS.md](DIRECTIONS.md). Every number on the page comes from the RexCheck repo; pools, tickers and dollar figures in demos are illustrative and labelled so.

## Audience

1. **DeFi traders** who have been rugged or fear it. They need to believe a RexCheck verdict is current, plain and honest about what it doesn't know.
2. **Builders of trading agents.** They need to see that the agent gets a machine-readable verdict and gets "no data" instead of a guess.

## One organising idea

**Every reading expires.** The page itself is always counting down.

## Beats

1. `hero` Every reading expires: one giant score draining over its shelf life, then going stale and being replaced.
2. `board` Eight networks, one board: every pool a mark on a hairline instrument dial, flaring on a new reading and cooling to stale.
3. `one-number` One number, one word: drag the score from 0 to 100 and watch the verdict, the advice and the flags behind it.
4. `token` Every pool for a token: search a symbol and see coverage across pools and networks, current readings only.
5. `alerts` Hear it when a pool turns: a pool replayed through RexCheck's alert rules; pick Telegram or webhook and a minimum severity, and see what is sent and what the cooldown holds.
6. `check` Check a pool: paste an address, pick a network, get a reading with its countdown; or copy the MCP config.

Footer: a giant RexCheck wordmark whose fill drains like the shelf-life bar.

## Conversion

- Primary action `check-pool`: the header button and the hero button scroll to the `check` beat. The check runs a simulated lookup and ends in a reading marked `data-state="success"`, with a quiet note that this is a showcase and the lookup is simulated.
- Secondary `connect-agent`: copy the MCP server config for Claude Desktop / Cursor.
- Tertiary `open-board`: "Open the live board" links to the Rails dashboard at `http://localhost:3000`.
- Objection "a score is just a guess" → `one-number` shows the reasons. "It'll be out of date" → `hero` and `board`. "My agent will trade on bad data" → the MCP config in `check`, which returns no score for a stale pool.

## Stack

Vite and vanilla TypeScript, plain CSS with custom properties, Archivo (width axis) and IBM Plex Mono self-hosted through Fontsource. No smooth-scroll library, no WebGL: the board is a 2D canvas with a static SVG poster. In `showcase/site/`, `pnpm dev`.
