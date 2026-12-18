# Benchmarks

These numbers describe one local machine. They are not production capacity, uptime, or trading safety.

## What is measured

`node tests/load/pool_status_bench.js` sends real HTTP requests to `GET /api/v1/mcp/pool_status` on `127.0.0.1` or `localhost`. Any other host throws before the first request. A 200 with the wrong address, a null score, or `freshness` other than `fresh` counts as a failure and the process exits non-zero.

The run is a smoke request, then repeated lookups at 1, 5, and 20 in-flight requests. Warmup requests are excluded from the percentiles and from throughput. Throughput is the measured request count divided by the time from the first measured request to the last. `POOLS_JSON` rotates more than one fresh pool through that load and checks stale and unavailable identities separately. Those checks are not fresh-load failures.

Set `GIT_REVISION`, `BENCH_HOST`, and `BENCH_CPU` so the JSON names the machine. A result without those fields is not something to cite. Do not compare it with the 18 Dec Windows single-pool run and call the difference a performance gain.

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

Local measurement on 18 Dec 2026 against committed revision `17ad6966bc746ee7246bd9e9056e8e39dd85a0ff` (`freshness-assessment`). The server under test was that committed tree.

Host: Windows, 11th Gen Intel Core i9-11900H (8 cores, 16 threads), 32 GB RAM. App: one Puma process in the development container (`rexcheck_e2e` on `127.0.0.1:3100`), 5 threads, PostgreSQL 16 and Redis 7 in Compose-equivalent containers on localhost. External polling was not running. The fixture was one synthetic pool (`0xgolden00000000000000000000000000000001` on `eth`) held fresh by the demo clock, score 88. Every response was checked for status 200, that identity, that score, and `freshness: "fresh"`. Failures: 0. Two runs, back to back. Warmup requests are excluded from the percentiles. Throughput divides the post-warmup request count by the whole scenario wall clock, so it is a little lower than a fully warmup-excluded rate.

| Run | Scenario | Requests | Failures | Throughput /s | P50 ms | P95 ms | P99 ms |
|---|---|---:|---:|---:|---:|---:|---:|
| 1 | 1 in flight | 35 | 0 | 4.15 | 198.33 | 267.66 | 328.94 |
| 1 | 5 in flight | 70 | 0 | 9.71 | 351.29 | 846.22 | 2420.98 |
| 1 | 20 in flight | 100 | 0 | 9.29 | 351.02 | 2662.65 | 6197.69 |
| 2 | 1 in flight | 35 | 0 | 3.84 | 216.70 | 327.95 | 353.26 |
| 2 | 5 in flight | 70 | 0 | 10.12 | 346.03 | 612.73 | 913.03 |
| 2 | 20 in flight | 100 | 0 | 9.48 | 347.11 | 4837.31 | 7843.09 |

At 20 in-flight requests the median stays near the 5-user median and the tail gets much slower. That is local saturation of this development process, not a production capacity result. JSON copies of the two runs are in `tmp/benchmarks/` (`pool_status_run1.json`, `pool_status_run2.json`, and `pool_status.json`) and are not committed.

## Rotating measurement on 18 Dec 2026

This run is not a comparison with the Windows table above and is not a claimed speedup. Dashboard `includes(:latest_scan)` already existed before the freshness branch. The query tests still only show that latest-scan reads stay bounded.

Host: Linux 6.12, Intel Xeon, 4 cores, one Puma process on 127.0.0.1:3199, PostgreSQL 16 and Redis 7 on the same machine. `REXCHECK_FRESHNESS_TTL_SECONDS=180`. External polling was not running. `git rev-parse HEAD` at the start of the run was `53ef5f88`; the server was that commit plus the uncommitted analyze, broadcast, and benchmark changes in this commit. Two fresh pools rotated (`0xbenchfresh…0001` on eth, score 88, and `0xbenchfresh…0002` on solana, score 76). A stale eth pool and an unavailable base pool were checked once per run and both matched. Fresh-load failures: 0. Warmup is excluded from the percentiles and from throughput.

| Run | Scenario | Requests | Failures | Throughput /s | P50 ms | P95 ms | P99 ms |
|---|---|---:|---:|---:|---:|---:|---:|
| 1 | 1 in flight | 35 | 0 | 117.83 | 3.84 | 27.08 | 90.02 |
| 1 | 5 in flight | 70 | 0 | 306.87 | 12.71 | 27.31 | 227.09 |
| 1 | 20 in flight | 100 | 0 | 315.73 | 12.75 | 633.87 | 774.98 |
| 2 | 1 in flight | 35 | 0 | 338.12 | 2.87 | 3.85 | 3.93 |
| 2 | 5 in flight | 70 | 0 | 319.94 | 12.43 | 19.22 | 246.42 |
| 2 | 20 in flight | 100 | 0 | 106.93 | 12.51 | 644.13 | 701.19 |
