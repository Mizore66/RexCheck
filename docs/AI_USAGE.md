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

- Default TTL is 180 seconds because the refresh job can revisit the newest five pools about once a minute and only five older pools per minute. A longer TTL would hide that limit.
- Observation time is the successful fetch time. GeckoTerminal's `pool_created_at` is a different fact.
- Legacy rows without `observed_at` are unavailable instead of being backfilled.
- Development Action Cable uses Redis so a separate worker can reach the browser. Tests still use the test adapter.
- The demo MCP sample is off unless `REXCHECK_MCP_DEMO=1`, and it has no trade recommendation.

## Still needs a human

- Confirm the 180 second default matches the product's tolerance for stale liquidity data.
- Review the identity migration on a copy of real data before production. Rollback cannot restore an address-only unique index after two networks share an address.
- Re-run the benchmark on the hardware you want to talk about. The committed procedure is not itself a measurement.
- A green GitHub Actions run has to be observed on the hosted workflow. A workflow file is not that run.
