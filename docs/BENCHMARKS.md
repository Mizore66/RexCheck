# Benchmarks

These numbers describe one local machine. They are not production capacity, uptime, or trading safety.

## What is measured

`node tests/load/pool_status_bench.js` sends real HTTP requests to `GET /api/v1/mcp/pool_status` on `127.0.0.1` or `localhost`. Any other host throws before the first request. A 200 with the wrong address, a null score, or `freshness` other than `fresh` counts as a failure and the process exits non-zero.

The run is a smoke request, then repeated lookups at 1, 5, and 20 in-flight requests. Warmup requests are excluded from the summary. Percentiles are computed from the measured samples. Throughput uses wall-clock time.

`tests/load/mcp_concurrency.js` is an opt-in k6 script with the same localhost guard. Its old 500-user and sub-50ms settings are not a result and are not the default. k6 is not part of CI.

## Setup

Use a seeded pool that stays fresh for the whole run (`REXCHECK_FRESHNESS_TTL_SECONDS` at the 180 second default, or longer only for the measurement window). Disable the ingestion container so it does not call GeckoTerminal. Record the git revision, CPU, Rails process count, and pool count next to the JSON.

```bash
node tests/load/pool_status_bench.js
```

Write the JSON to `tmp/benchmarks/pool_status.json` when you need to keep it. That directory is gitignored.

## Query shape

Dashboard latest-scan reads are checked in `test/integration/dashboard_and_queries_test.rb`. The page already used `includes(:latest_scan)`. The added guard checks that 50 pools on one network do not add a query per pool, and that extra networks do not add a query per network. Token analysis includes `:latest_scan` instead of `:pool_scans`. `list_tokens` reads the pool table once and groups symbols in Ruby.

If a before-state from `ca17598` was not remeasured on the same machine, report the result as verified bounded latest-scan queries rather than a percentage reduction.

## Results

Local measurement on 18 Dec 2026. The working tree was the freshness branch before its commit; `git rev-parse HEAD` was still `ca17598`. The server under test was that tree.

Host: Windows, 11th Gen Intel Core i9-11900H (8 cores, 16 threads), 32 GB RAM. App: one Puma process in the development container, 5 threads, PostgreSQL 16 and Redis 7 in Compose-equivalent containers on localhost. External polling was not running. The fixture was one synthetic pool (`0xgolden00000000000000000000000000000001` on `eth`) held fresh by the demo clock, score 88. Every response was checked for status 200, that identity, that score, and `freshness: "fresh"`. Failures: 0. Two runs, back to back. Warmup requests are excluded from the percentiles. Throughput divides the post-warmup request count by the whole scenario wall clock, so it is a little lower than a fully warmup-excluded rate.

| Run | Scenario | Requests | Failures | Throughput /s | P50 ms | P95 ms | P99 ms |
|---|---|---:|---:|---:|---:|---:|---:|
| 1 | 1 in flight | 35 | 0 | 7.33 | 116.61 | 130.07 | 138.17 |
| 1 | 5 in flight | 70 | 0 | 16.90 | 207.07 | 294.01 | 2346.28 |
| 1 | 20 in flight | 100 | 0 | 15.74 | 206.18 | 2829.59 | 3638.08 |
| 2 | 1 in flight | 35 | 0 | 7.15 | 114.03 | 171.77 | 172.09 |
| 2 | 5 in flight | 70 | 0 | 17.01 | 207.87 | 285.65 | 2314.14 |
| 2 | 20 in flight | 100 | 0 | 15.40 | 207.81 | 2846.28 | 4679.22 |

At 20 in-flight requests the median stays near the 5-user median and the tail gets much slower. That is local saturation of this development process, not a production capacity result. JSON copies of the two runs are in `tmp/benchmarks/` and are not committed.
