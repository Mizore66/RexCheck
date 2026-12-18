/**
 * Local-only benchmark for GET /api/v1/mcp/pool_status.
 * Refuses any host other than localhost or 127.0.0.1.
 *
 *   node tests/load/pool_status_bench.js
 *
 * Env:
 *   BASE_URL   default http://127.0.0.1:3000
 *   ADDRESS    pool address that is fresh for the whole run
 *   NETWORK    default eth
 *   SCORE      expected fresh health_score
 *   POOLS_JSON JSON array of {address, network, expect, score?} rotated
 *              through the fresh load. expect "stale" and "unavailable"
 *              are checked separately and are not fresh-load failures.
 */

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:3000";
const ADDRESS = process.env.ADDRESS || "0x88e6a0c2ddd26feeb64f039a2c41296fcb3f5640";
const NETWORK = process.env.NETWORK || "eth";
const EXPECTED_SCORE = process.env.SCORE ? Number(process.env.SCORE) : null;

function assertLocal(url) {
  const parsed = new URL(url);
  if (!["127.0.0.1", "localhost"].includes(parsed.hostname)) {
    throw new Error(`Refusing to benchmark non-local host ${parsed.hostname}`);
  }
}

function percentile(sorted, p) {
  if (sorted.length === 0) return null;
  const index = Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1);
  return sorted[Math.max(0, index)];
}

function poolUrl(pool) {
  return `${BASE_URL}/api/v1/mcp/pool_status?address=${encodeURIComponent(pool.address)}&network=${encodeURIComponent(pool.network)}`;
}

function accepts(body, response, error, pool) {
  if (error || !response || response.status !== 200 || !body) return false;
  if (body.pool_address !== pool.address || body.network !== pool.network) return false;
  if (body.freshness !== pool.expect) return false;
  if (pool.expect === "fresh") {
    if (body.health_score == null) return false;
    if (pool.score != null && body.health_score !== pool.score) return false;
  }
  return true;
}

async function once(pool) {
  const started = performance.now();
  let response;
  let body = null;
  let error = null;
  try {
    response = await fetch(poolUrl(pool), { headers: { Accept: "application/json" } });
    body = await response.json();
  } catch (err) {
    error = err.message;
  }
  const ended = performance.now();
  return {
    ms: ended - started,
    started,
    ended,
    failed: !accepts(body, response, error, pool),
    status: response?.status ?? 0,
    error,
    freshness: body?.freshness ?? null,
    score: body?.health_score ?? null
  };
}

function summarize(name, samples, warmup) {
  const measured = samples.filter(Boolean).slice(warmup);
  const latencies = measured.map((sample) => sample.ms).sort((a, b) => a - b);
  const failures = measured.filter((sample) => sample.failed).length;
  const measuredElapsed = measured.length > 1 ? Math.max(measured[measured.length - 1].ended - measured[0].started, 1) : Math.max(measured[0]?.ms || 1, 1);
  return {
    scenario: name,
    requests: measured.length,
    warmup_excluded: warmup,
    failures,
    error_rate: measured.length ? Number((failures / measured.length).toFixed(4)) : 1,
    throughput_per_sec: Number(((measured.length / measuredElapsed) * 1000).toFixed(2)),
    p50_ms: latencies.length ? Number(percentile(latencies, 50).toFixed(2)) : null,
    p95_ms: latencies.length ? Number(percentile(latencies, 95).toFixed(2)) : null,
    p99_ms: latencies.length ? Number(percentile(latencies, 99).toFixed(2)) : null,
  };
}

function configuredPools() {
  if (!process.env.POOLS_JSON) {
    return [{ address: ADDRESS, network: NETWORK, expect: "fresh", score: EXPECTED_SCORE }];
  }
  const parsed = JSON.parse(process.env.POOLS_JSON);
  if (!Array.isArray(parsed) || parsed.length === 0) throw new Error("POOLS_JSON must be a non-empty array");
  return parsed.map((pool) => ({
    address: pool.address,
    network: pool.network,
    expect: pool.expect || "fresh",
    score: pool.score ?? null
  }));
}

async function runScenario(pools, concurrency, requests) {
  const samples = [];
  let next = 0;
  const rotating = pools.filter((pool) => pool.expect === "fresh");
  if (rotating.length === 0) throw new Error("at least one fresh pool is required");
  async function worker() {
    while (true) {
      const index = next;
      next += 1;
      if (index >= requests) return;
      samples[index] = await once(rotating[index % rotating.length]);
    }
  }
  await Promise.all(Array.from({ length: concurrency }, () => worker()));
  return { samples };
}

async function checkOthers(pools) {
  const checks = [];
  for (const pool of pools.filter((item) => item.expect !== "fresh")) {
    const sample = await once(pool);
    checks.push({ address: pool.address, network: pool.network, expect: pool.expect, failed: sample.failed, freshness: sample.freshness, status: sample.status });
    if (sample.failed) {
      console.error(JSON.stringify({ failed_check: checks.at(-1) }, null, 2));
      process.exit(1);
    }
  }
  return checks;
}

async function main() {
  assertLocal(BASE_URL);
  const pools = configuredPools();
  const fresh = pools.filter((pool) => pool.expect === "fresh");
  const smoke = await once(fresh[0]);
  if (smoke.failed) {
    console.error(JSON.stringify({ smoke, pool: fresh[0] }, null, 2));
    process.exit(1);
  }
  const checks = await checkOthers(pools);
  const scenarios = [
    ["vu_1", 1, 40, 5],
    ["vu_5", 5, 80, 10],
    ["vu_20", 20, 120, 20],
  ];
  const results = [];
  for (const [name, concurrency, requests, warmup] of scenarios) {
    const run = await runScenario(pools, concurrency, requests);
    const summary = summarize(name, run.samples, warmup);
    summary.concurrency = concurrency;
    summary.rotated_pools = fresh.length;
    results.push(summary);
    if (summary.error_rate > 0) {
      console.error(JSON.stringify({ failed_scenario: summary }, null, 2));
      process.exit(1);
    }
  }
  const report = {
    revision: process.env.GIT_REVISION || null,
    host: process.env.BENCH_HOST || null,
    cpu: process.env.BENCH_CPU || null,
    base_url: BASE_URL,
    fresh_pools: fresh.map((pool) => ({ address: pool.address, network: pool.network })),
    other_checks: checks,
    warmup_excluded_from_throughput: true,
    scenarios: results,
  };
  console.log(JSON.stringify(report, null, 2));
}

main();
