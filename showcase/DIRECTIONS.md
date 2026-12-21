# RexCheck · showcase site directions

Stage 4 · 20 December 2026 · Owner picks one, or mixes them.

[Play the motion studies](directions/index.html) (open the file in a browser, or `pnpm dlx serve showcase/directions`).

## What RexCheck is, in one paragraph

RexCheck scores the health of DeFi liquidity pools across eight networks (Ethereum, Solana, Base, Arbitrum, Polygon, BNB Chain, Avalanche, Optimism). A Python worker pulls pools from GeckoTerminal. A Rails app scores each one from 0 to 100 with an XGBoost model and labels it SAFE, WARNING or DANGER, with advice: trade with caution, monitor closely, do not trade. It flags thin liquidity (under $10,000), suspected wash trading (24h volume above ten times the reserve) and pools under an hour old. The thing nobody else does: **every reading expires.** A score is current for 180 seconds. After that RexCheck withholds the score and the advice and shows the pool as stale, because a stale "SAFE" is the most dangerous thing a trader can see. The same readings are served to AI agents through an MCP server (`pool_status`, `token_analysis`, `list_tokens`) and a JSON API, which refuse to invent a recommendation when they have no current reading.

## Selling points the site must land, in order

1. **A score you can trust right now, and only right now.** The 180-second shelf life, the countdown, the stale state that hides the verdict.
2. **One number, one word, one instruction.** 0 to 100, SAFE / WARNING / DANGER, and what to do about it, with the reasons in plain words.
3. **The three tells of a bad pool.** Thin liquidity, wash trading, a pool born an hour ago.
4. **Built for agents.** Your trading agent asks RexCheck before it swaps; when there's no current reading it gets "no data", never a guess.
5. **Search a token, see every pool.** Coverage across pools and networks, with only current readings counted.
6. **Eight networks, one live board.** Updates stream in without a reload.

Proof the repo actually supports: a held-out test of 1,667 pools with one rug scored safe and one safe pool scored as danger (`lib/ml_models/feature_schema.json`), 2.8 ms average inference, 3.3 ms p99. **Risk:** the same file reports a PR-AUC of 0.99999, which looks like label leakage rather than skill. I'd quote the latency and the "1 in 1,667" honestly framed as a held-out test, and never put "99.9% accurate" on a hero.

Primary action: **Check a pool** (an inline, simulated lookup on the page that plays a real-shaped response). Second: **Connect your agent** (the MCP config, copyable). Locally, "Open the live board" links to the Rails dashboard at `localhost:3000`.

## Three directions

| | Direction | The protagonist | The feeling |
|---|---|---|---|
| A | [**Shelf Life**](#a--shelf-life) | One score, draining | A Swiss instrument. Klein blue, giant numerals, time made visible |
| B | [**Inspection Tag**](#b--inspection-tag) | A paper tag stamped and dated | Tactile, editorial, industrial print. A certificate that goes out of date |
| C | [**Live Field**](#c--live-field) | Thousands of pools lighting and fading | Cinematic and alive. The whole market breathing in deep ultramarine |

All three share: the 58px header, the headline alone in the hero (no eyebrow, no marquee), each section fitting one 1366×768 screen, hover that plays by itself, reveals in place (no sideways scroll entrances), a branded loader that flows into the hero (you asked for quality loading), and a phone storyboard of its own.

---

### A · Shelf Life

**Idea.** A health score is perishable, so show it perishing. The page is built around one huge numeral that is always counting down.

**Look.** Grows out of RexCheck's existing brand: Signal ultramarine (`#1F2BDB`) as full-bleed colour blocks, chalk ground, ink navy. Status colours (jade, saffron, vermilion) appear only as verdicts, never as decoration. Archivo expanded at heavy weight for numerals, Archivo normal for text, Plex Mono only for addresses. Stale is always a diagonal hatch. Feels like Teenage Engineering meets a Swiss rail clock.

**Loader.** A single hairline fills left to right across the blue field as fonts and the hero load, then *reverses* and starts draining: the loader becomes the hero's shelf-life bar. No splash screen; the page was already there.

**Hero.** Blue field, left: "Every reading expires." Right: a giant `88`, SAFE in jade, "Trade with caution", and a bar draining from 180s. Hover the numeral and the pool's reasons unfold beneath it. If you sit and watch, it hits zero, the numeral hatches over, the verdict disappears and the word STALE takes its place, then a fresh reading arrives. The hero literally demonstrates the product in three minutes; a "skip" fast-forwards it.

**Beats.** 1 hero · 2 *why it expires* (a pinned timeline: observed, 180s, stale, refreshed) · 3 *one number, one word* (scrub the score 0→100 and watch the band, word and advice change) · 4 *three tells* (three tall colour blocks, each a flag with its threshold) · 5 *ask before you swap* (agent call and response, typed) · 6 *every pool for a token* · 7 *check a pool* (the action) · footer: a giant RexCheck wordmark filled with the draining bar.

**Phone.** A portrait numeral filling the screen, the bar running down the right edge like a fuel gauge; beats become a vertical stack of "readings" you swipe through, each with its own countdown.

**References.** Shift5 (flat colour field, huge type); Retool (product framed on a blue field, Mobbin); Hallmark scroll choreography (pinned chapter); emil-design-eng (crisp motion).

**Riskiest part.** Restraint: typographic directions die if the numerals and grid aren't perfect. Lowest build risk of the three.

---

### B · Inspection Tag

**Idea.** In the physical world, things that must be checked carry a tag: the lift certificate, the fire extinguisher card, the produce label. Each says who checked it, what they found, and *until when* it's valid. RexCheck is that tag for a liquidity pool.

**Look.** Warm cardstock tags in three colours (jade for SAFE, saffron for WARNING, vermilion for DANGER) on a deep ink-blue workbench, with punched eyelets, string, perforations, rubber stamps, and a typewriter-mono "VALID UNTIL 12:03:00". Generated macro photography of real tags and stamps gives it texture and place. Type: a condensed grotesk for stamps, a serif for the editorial lines. Feels like an Aesop or Cereal shoot of a safety inspector's kit.

**Loader.** A rubber stamp comes down on the blank tag: thunk, the RexCheck mark lands in ink, lifts, and the tag swings into the hero on its string.

**Hero.** One tag, large, swinging gently on its string and answering the cursor (it tilts toward the pointer). "Checked. Dated. Expiring." Stamped SAFE 88, the inspector's line "Liquidity $2.4M · volume healthy · 14 days old", and VALID UNTIL counting down. When it expires a red diagonal STALE stamp is struck over it and the score is punched out.

**Beats.** 1 hero tag · 2 *what's on the tag* (a callout anatomy of the tag: score, verdict, reasons, expiry) · 3 *the three tells* (three tags, each stamped with a flag, hover to read the finding) · 4 *the rack* (a pegboard of tags across eight networks, some fresh, some stale-stamped, updating) · 5 *agents read the tag too* (the tag rendered as the JSON an agent gets) · 6 *check a pool* (type an address, a blank tag is filled in and stamped) · footer: a pegboard of tags you can flick.

**Phone.** One tag fills the portrait screen; swipe to flip it over for the reasons on the back; the rack becomes a deck you thumb through.

**References.** taste.md's love of texture, tailored highlights and photography with place; Bencho (tactile physical objects, receipts, stamps); Osmo (film grain); Kopp preloaders (logo-led loader).

**Riskiest part.** The tag must look photographed, not drawn: it needs 4 to 6 generated macro images (tags, stamps, string, workbench) at roughly US$1–3 through Grok, approved before spend. Most memorable, least "crypto".

---

### C · Live Field

**Idea.** The market is thousands of pools, each with a reading that's born and dies every three minutes. Show all of it, alive.

**Look.** Deep ultramarine night (`#060A2E`, never black, never terminal green), a WebGL field of a few thousand points arranged in eight soft orbits, one per network. Each point is a pool: it flares in its verdict colour when a reading arrives, then cools over 180 seconds to a hatched grey ring. The cursor is a scanning lens; hover a point and its reading opens beside it. Type is a sharp grotesk with tabular numerals, glass panels kept to a minimum. Feels like a Linear or Perplexity launch film running live.

**Loader.** The field starts as a single point that splits into eight orbits as assets load, the count ticking up ("2,418 pools"), then the camera eases back into the hero.

**Hero.** The field behind "Know which pools are safe. Right now." with a live ticker of readings arriving and expiring. Scroll pushes the camera into one pool, and that pool's reading becomes the next section.

**Beats.** 1 field · 2 *into one pool* (camera dive, its score and reasons) · 3 *the clock* (the field speeds up: you watch readings flare and cool; stale points hatch) · 4 *three tells* (the field filters: only thin-liquidity pools light, then wash trading, then newborns) · 5 *your agent asks* (a chat with an agent calling `pool_status`; the matching point pulses in the field) · 6 *token view* (search "PEPE", every matching pool lights across networks) · 7 *check a pool* · footer: the field at rest.

**Phone.** The field becomes a portrait column of orbits; drag to rotate; tapping a point opens its reading as a bottom sheet; a static poster replaces WebGL on low-power phones and in in-app browsers.

**References.** Shopify Editions' spatial MCP section and AgentMail's perspective grid (Mobbin); Perplexity Personal Computer (cinematic); Originkit (cursor-reactive particles); HorizonX; threejs-performance.

**Riskiest part.** A particle field is the most generic idea in crypto unless every point visibly *means* a pool and a lifetime. Highest performance cost; needs a poster fallback and strict budget. Most "million-dollar startup".

---

## My recommendation

**A · Shelf Life, borrowing C's agent beat.** It's the only one where the site's signature move is the product's own idea (expiry) rather than a metaphor for it, it builds on RexCheck's existing brand, and it's the one I can finish to a paid studio's standard without paid imagery. If you want it to feel more cinematic, C's field can live in the footer or the token beat rather than the hero.
