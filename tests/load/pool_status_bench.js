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

async function once(url) {
  const started = performance.now();
  let response;
  let body = null;
  let error = null;
  try {
    response = await fetch(url, { headers: { Accept: "application/json" } });
    body = await response.json();
  } catch (err) {
    error = err.message;
  }
  const ms = performance.now() - started;
  const failed = Boolean(error) || !response || response.status !== 200 || body?.freshness !== "fresh" || body?.pool_address !== ADDRESS || body?.network !== NETWORK || body?.health_score == null || (EXPECTED_SCORE != null && body.health_score !== EXPECTED_SCORE);
  return { ms, failed, status: response?.status ?? 0, error, freshness: body?.freshness ?? null, score: body?.health_score ?? null };
}

async function runScenario(url, concurrency, requests) {
  const samples = [];
  let next = 0;
  async function worker() {
    while (true) {
      const index = next;
      next += 1;
      if (index >= requests) return;
      samples[index] = await once(url);
    }
  }
  const started = performance.now();
  await Promise.all(Array.from({ length: concurrency }, () => worker()));
  return { samples, elapsedMs: performance.now() - started };
}

function summarize(name, samples, warmup, elapsedMs) {
  const measured = samples.filter(Boolean).slice(warmup);
  const latencies = measured.map((sample) => sample.ms).sort((a, b) => a - b);
  const failures = measured.filter((sample) => sample.failed).length;
  const measuredElapsed = Math.max(elapsedMs - 0, 1);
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

async function main() {
  assertLocal(BASE_URL);
  const url = `${BASE_URL}/api/v1/mcp/pool_status?address=${encodeURIComponent(ADDRESS)}&network=${encodeURIComponent(NETWORK)}`;
  const smoke = await once(url);
  if (smoke.failed) {
    console.error(JSON.stringify({ smoke, url }, null, 2));
    process.exit(1);
  }
  const scenarios = [
    ["vu_1", 1, 40, 5],
    ["vu_5", 5, 80, 10],
    ["vu_20", 20, 120, 20],
  ];
  const results = [];
  for (const [name, concurrency, requests, warmup] of scenarios) {
    const run = await runScenario(url, concurrency, requests);
    const summary = summarize(name, run.samples, warmup, run.elapsedMs);
    summary.concurrency = concurrency;
    results.push(summary);
    if (summary.error_rate > 0) {
      console.error(JSON.stringify({ failed_scenario: summary }, null, 2));
      process.exit(1);
    }
  }
  const report = {
    revision: process.env.GIT_REVISION || null,
    url,
    address: ADDRESS,
    network: NETWORK,
    scenarios: results,
  };
  console.log(JSON.stringify(report, null, 2));
}

main();
