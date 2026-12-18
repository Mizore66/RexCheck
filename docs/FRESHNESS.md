# Freshness contract

A pool is current only while `server_time < observed_at + TTL`. The browser receives `expires_at` and `server_time`. It does not keep a second copy of the business rule.

## Identity

A pool is `(network_id, pool_address)`. Addresses are case-sensitive, which matters for Solana. The old address-only unique index is replaced by `index_pools_on_network_id_and_pool_address`.

Rollback of that migration drops the composite unique index and restores the address-only index. If two networks already share an address, the down migration fails. Do not delete those rows to force it through. History is not merged.

`bundle exec rails runner script/rehearse_identity_migration.rb` repeats that limit on throwaway databases: one where two networks share an address, and one where they do not. It also keeps a legacy scan with no observation time and a Redis payload that the migration does not read. The script is the rehearsal for a synthetic copy. Run it again on an approved copy of real data before production.

## Observation time

GeckoTerminal pool payloads do not include an observation timestamp. `pool_created_at` is when the pool was created, not when we saw it. A successful fetch records:

| Writer | `observation_clock` | Meaning |
|---|---|---|
| Python worker | `worker_fetch` | UTC time after a successful HTTP 200 and JSON parse |
| Rails refresh job | `rails_fetch` | UTC time after a successful response parse |
| Demo seed | `demo_seed` | Seed-process clock, not a provider timestamp |

`pool_scans.scanned_at` is processing time. A delayed job can insert a scan that is already stale. Legacy rows with `observed_at` NULL are unavailable. They are not backfilled with the current time.

## TTL

`REXCHECK_FRESHNESS_TTL_SECONDS` defaults to **180**.

`UpdateExistingPoolsJob` runs every minute and refreshes 10 pools: the 5 newest, then 5 of the remainder, oldest observation first, with about a one second pause. GeckoTerminal's public budget is about 30 requests per minute, so the batch stays at 10. The newest pools can stay inside 180 seconds. Older pools rotate every `ceil((N - 5) / 5)` minutes. Past that, they show as stale. The TTL is not lengthened to hide the backlog.

The local demo and Playwright scenario set the TTL to **120** seconds. That value is not a production default.

Clock skew tolerance is **5 seconds**, inclusive. `observed_at == now + 5s` can be fresh. `observed_at == now + 6s` is not an observation.

A stale or invalid update does not replace the latest valid observation or extend its expiry. The same volume and reserve with a newer `observed_at` does.

## Worker replay

The worker no longer suppresses unchanged volume and reserve. The Redis key `rexcheck:observation_replay:{sha256}` lives for 600 seconds and is written only after `RPUSH` succeeds. It suppresses the same `(network, address, observed_at)` event. Rails also ignores a second insert of that observation time. A failed queue write leaves no marker, so the next attempt can queue.

## Wire JSON

`GET /api/v1/mcp/pool_status?address=&network=`

Fresh:

```json
{
  "pool_address": "0xexample",
  "network": "eth",
  "freshness": "fresh",
  "observed_at": "2026-06-01T12:00:00Z",
  "expires_at": "2026-06-01T12:03:00Z",
  "server_time": "2026-06-01T12:01:00Z",
  "observation_clock": "worker_fetch",
  "status": "SAFE",
  "health_score": 88,
  "recommendation": "TRADE_WITH_CAUTION",
  "flags": [],
  "degraded_refresh": false,
  "degraded_refresh_reason": null,
  "historical": null
}
```

Expired last valid observation:

```json
{
  "freshness": "stale",
  "observed_at": "2026-06-01T12:00:00Z",
  "expires_at": "2026-06-01T12:03:00Z",
  "status": "UNKNOWN",
  "health_score": null,
  "recommendation": null,
  "flags": [],
  "historical": {
    "label": "last_valid_observation",
    "health_score": 88,
    "status": "SAFE",
    "recommendation": "TRADE_WITH_CAUTION",
    "flags": []
  }
}
```

Known pool, no valid observation (`200`, not `404`):

```json
{
  "freshness": "unavailable",
  "observed_at": null,
  "expires_at": null,
  "status": "UNKNOWN",
  "health_score": null,
  "recommendation": "NO_DATA_AVAILABLE",
  "flags": [],
  "historical": null
}
```

`NO_DATA_AVAILABLE` is the existing non-actionable sentinel. Stale responses use `null` instead of a trade instruction. Missing `address` or `network` is HTTP 400. An unknown pair is HTTP 404. Responses send `Cache-Control: no-store`.

Token aggregation (`/analyze` and `/api/v1/mcp/token_analysis`) uses the same assessments. Only fresh pools enter the min, max, average, flags, and recommendation. The payload includes `pool_count`, `eligible_count`, `excluded_count`, and `coverage` of `complete`, `partial`, or `none`. A symbol matches base or quote text. It is not a unique asset id. No eligible pools produce a null average and a null recommendation, not a divide-by-zero.

## Reading the logs

Structured JSON lines use `event`:

| Event | Meaning |
|---|---|
| `refresh_failed` | Provider timeout, 429, 5xx, bad payload, or scoring failure. `observed_at` is unchanged. |
| `observation_recorded` with large `queue_lag_seconds` | The fetch time was fine and the item waited in Redis or the job. That is local backlog. |
| `late_observation_ignored` | An older observation arrived after a newer one and did not move the pointer. |
| `observation_recovered` | A fresh observation replaced a stale or unavailable current state. |
| `observation_replayed` | The same observation time was delivered again. |

Provider delay shows up as `refresh_failed` or as a worker error with no new `observed_at`. Browser disconnect shows a fresh API response while the open page does not change until reconnect. Focusing a tab that was hidden for more than five seconds recomputes expiry immediately and requests one Turbo visit so a missed broadcast can catch up. A visible page expires from `expires_at` with no server event.

## Cable

Development Action Cable uses Redis so a Solid Queue worker in another process can update a connected browser. Test runs use the test adapter. Production was already Redis.
