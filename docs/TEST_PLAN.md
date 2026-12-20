# Test plan

Acceptance criteria map to these checks. All of them run without GeckoTerminal credentials.

| Criterion | Test |
|---|---|
| Old observation is not a current recommendation | `test/integration/stale_observation_contract_test.rb` |
| Before, at, and after expiry; clock skew; zero vs missing | `test/services/pool_assessment_test.rb`, `test/services/observation_contract_test.rb` |
| Risk bands 0, 49, 50, 79, 80, 100 and heuristic/ML labels | `test/services/risk_calculator_test.rb` |
| Replay vs unchanged newer observation, late write, tie, rollback | `test/services/observation_contract_test.rb` |
| Cross-network identity and case-sensitive addresses | `test/models/pool_identity_test.rb` |
| Worker payload to Redis to Postgres, malformed item, refresh failure, 429 | `test/jobs/ingestion_and_refresh_test.rb` |
| Worker hash TTL, replay, queue failure, 429, timeout | `worker/tests/test_observation_queue.py` |
| Real Redis handoff into the Rails consumer | `worker/tests/test_observation_queue.py` `test_real_redis_handoff_to_rails_consumer` |
| Polling tiers, rate budget, backoff and batching | `worker/tests/test_scheduler.py` |
| Scheduler loop: 429 pause, errors, missing pools, budget held over 10 minutes, restart state | `worker/tests/test_poller.py` |
| Freshness follows the poll cadence; Rails stands down while the scheduler runs | `test/services/poll_cadence_test.rb` |
| Cadence on pool rows, polling panel, `/api/v1/scheduler` | `test/integration/polling_display_test.rb` |
| Routed pool and token JSON, HTML agreement, 400/404 | `test/integration/assessment_api_test.rb` |
| Dashboard text, counts, bounded SQL | `test/integration/dashboard_and_queries_test.rb` |
| Golden 12:00 / 12:01:59 / 12:02:00 / 12:02:10 timeline | `test/integration/golden_timeline_test.rb` |
| MCP text and JSON, offline, 404, null recommendation, two networks | `mcp_server/freshness.test.js` |
| Browser expiry without a reload, recovery, late update, narrow viewport | `e2e/freshness.spec.js` |
| Alert rules, thresholds, cooldown, escalation, late and replayed readings | `test/services/alerts/detector_test.rb`, `test/services/alerts/recording_test.rb`, `test/services/observation_readings_test.rb` |
| Webhook SSRF policy, HMAC signature, delivery retries, Telegram skipped without a token | `test/services/alerts/webhook_test.rb`, `test/jobs/alert_delivery_test.rb` |
| Alert pages, subscribe flow, Telegram linking, alerts and history API | `test/integration/alerts_pages_test.rb` |
| Pool history chart, webhook subscribe, live alert on open pages, signed delivery, dark mode | `e2e/alerts.spec.js` |

## Regression that was visible on `ca17598`

Symptom: a scan from two days ago was still returned as `health_score: 100`, `status: SAFE`, `recommendation: TRADE_WITH_CAUTION`.

Reproduction: create a pool, attach a scan with `scanned_at` two days ago, `GET /api/v1/mcp/pool_status`.

Cause: consumers treated `latest_scan` as current. There was no observation clock, and missing scores were coerced toward zero in the dashboard.

Fix: `PoolAssessment` derives freshness at an explicit time. Current score and recommendation are nil once `now >= observed_at + TTL`. Legacy rows without `observed_at` are unavailable.

The expected failure on the baseline is `freshness` missing and `recommendation == "TRADE_WITH_CAUTION"`. After the change the same test expects `stale` or `unavailable`, a null score, and no trade recommendation.

## Commands

```bash
bundle exec rails db:test:prepare
bundle exec rails test
bundle exec ruby script/check_freshness_coverage.rb
python -m pytest -q
npm test --prefix mcp_server
npx playwright test e2e/freshness.spec.js --retries=0
npx playwright test e2e/presentation.spec.js --retries=0
```

The presentation spec is the reviewer recording. It seeds `script/seed_presentation.rb` into `DATABASE_NAME` (use `rexcheck_presentation` for a dataset that is not the isolated test database), records `demo.webm`, and writes screenshots only after the matching assertion passes. Those files go to `tmp/presentation/` and are not committed.

```bash
export DATABASE_NAME=rexcheck_presentation
export REXCHECK_E2E_CLOCK=1
export REXCHECK_FRESHNESS_TTL_SECONDS=120
npx playwright test e2e/presentation.spec.js --retries=0
npx playwright test e2e/freshness.spec.js --repeat-each=10 --retries=0
```

Playwright needs PostgreSQL, Redis, built assets, and `bash bin/e2e_server` (or the config's webServer). On a machine where `bundle` is not on the host path, set `REXCHECK_E2E_CONTAINER` to a running app container and `E2E_REUSE_SERVER=1`. Load testing is opt-in and is not part of CI.

## Local browser evidence

On 18 Dec 2026 the expiry and recovery test passed once, then **10/10** more times with `--retries=0` and one worker. No first-attempt failures. The narrow-viewport test passed in the same session. Screenshots from a passing run are written to `tmp/reviewer/` (`fresh.png`, `stale.png`, `recovered.png`, `narrow.png`) and are not committed. This was a local run, not a hosted CI run.

## Simulated incidents

The golden timeline and the refresh job tests use fake HTTP results and `travel_to`. They are not records of a production incident.

## Migration rehearsal

On 18 Dec 2026, migration `20260501000001_align_pool_identity_and_observation_time.rb` was rehearsed in an isolated local PostgreSQL 16 database (`rexcheck_migration_rehearsal`) starting from the pre-freshness schema (`20260428011505`) seeded with 100 real GeckoTerminal pools and 100 legacy scans across 5 networks (`solana`, `eth`, `bsc`, `near`, `polygon_pos`) from `testcases/recent_tokens_data.json`. There was no production database dump on this machine; this rehearsal validates the migration against real GeckoTerminal pool shapes rather than an approved production snapshot.

- **Forward (`up`)**: Completed in `0.0869s`. All 100 pools and 100 scans were preserved; all 100 legacy scans kept `observed_at = NULL` (not backfilled); `pool_scans.health_score` default changed from `0` to `nil`; `index_pools_on_pool_address` was replaced by unique `index_pools_on_network_id_and_pool_address`; `PoolAssessment.for_pool` reported legacy rows as `freshness: "unavailable"`, `health_score: nil`, `recommendation: "NO_DATA_AVAILABLE"`.
- **Clean rollback (`down`) before shared-address rows**: Reverted in `0.0954s` and re-migrated `up` in `0.0894s` with all 100 pools and 100 scans intact.
- **Shared-address rollback safety**: After inserting a shared address (`0xshared0000000000000000000000000000000001`) on both `eth` and `arbitrum` (102 pools total), `down` failed as expected when attempting to recreate the address-only unique index, and both shared-address rows remained intact (no rows deleted).
