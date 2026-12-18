# AI usage

An AI coding agent implemented the freshness contract in this branch from a written handover. The notes below are part of that work, not a team process or an approval.

## What was generated

Rails assessment, ingestion, dashboard, API, worker, and MCP changes, plus tests, CI, and these docs. The existing risk penalties, Rails 8 stack, and Hotwire dashboard were kept.

## How it was checked

- The agent read the baseline at `ca17598` before editing.
- Rails, Python, and Node tests were added in the same change as the behavior they describe.
- The agent was instructed to run those tests, the Playwright repeat, and the local benchmark, and to record the actual output rather than a target.
- Query-count assertions check shape. They do not claim a percentage improvement over an unreproduced baseline.

## Judgment calls

- Default TTL is 180 seconds because the refresh job can revisit the newest five pools about once a minute and only five older pools per minute. A longer TTL would hide that limit. Confirmed as the current product default on 18 Dec 2026.
- Observation time is the successful fetch time. GeckoTerminal's `pool_created_at` is a different fact.
- Legacy rows without `observed_at` are unavailable instead of being backfilled.
- Development Action Cable uses Redis so a separate worker can reach the browser. Tests still use the test adapter.
- The demo MCP sample is off unless `REXCHECK_MCP_DEMO=1`, and it has no trade recommendation.

## Observed

- Hosted CI on `freshness-assessment` passed at `53ef5f88` after the aiohttp cap and the `Net::HTTP` load-order fix: https://github.com/Mizore66/RexCheck/actions/runs/50249702232
- The identity migration was rehearsed on throwaway databases with a synthetic representative copy (`script/rehearse_identity_migration.rb`). Shared addresses block rollback and the rows stay. A database that never shared an address rolls back without losing the legacy scan. Redis queue payloads are not touched. This is not a production dump.
- Until this branch is released, describe the work as implemented. Do not describe it as shipped.

## Still needs a human

- Landing `freshness-assessment` on `master`, and any production release, are separate decisions.
- A production copy of real pool data was not available here. Rehearse the same migration script against an approved copy before production. Do not delete shared-address rows to force the old unique index back.
- The benchmark procedure can be cited only for a run whose host, CPU, revision, rotating pools, stale check, and no-data check are recorded with it. The earlier Windows numbers were a single pool measured before the freshness commit. They are not a gain over that baseline. Dashboard eager loading of `latest_scan` predates this branch; the query checks show the reads stay bounded.
