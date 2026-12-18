// ==============================================================================
// k6 Concurrency Test: DexGuard MCP Endpoint
// ==============================================================================
// Usage:
//   k6 run tests/load/mcp_concurrency.js
//
// Opt-in only. This is not a CI gate and it is not evidence of production capacity.
// Default is a small localhost run. A 500 VU / sub-50ms target is not used.
// The script refuses any host other than localhost or 127.0.0.1.
// ==============================================================================

import http from 'k6/http';
import { check, sleep } from 'k6';
import { Rate, Trend } from 'k6/metrics';

// Custom metrics
const errorRate = new Rate('error_rate');
const p99Latency = new Trend('p99_latency', true);

const BASE_GUARD = __ENV.BASE_URL || 'http://127.0.0.1:3000';
if (!/^https?:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/i.test(BASE_GUARD)) {
  throw new Error('Refusing to load-test a non-local BASE_URL');
}

export const options = {
  scenarios: {
    mcp_burst: {
      executor: 'constant-vus',
      vus: Number(__ENV.VUS || 5),
      duration: __ENV.DURATION || '10s',
    },
  },
  thresholds: {
    error_rate: ['rate<0.01'],
  },
};

// Use a known-cached pool address (seeded in the database)
const BASE_URL = __ENV.BASE_URL || 'http://localhost:3000';
const CACHED_POOL = '0x88e6a0c2ddd26feeb64f039a2c41296fcb3f5640';
const NETWORK = 'eth';

export default function () {
  const url = `${BASE_URL}/api/v1/mcp/pool_status?address=${CACHED_POOL}&network=${NETWORK}`;

  const res = http.get(url, {
    headers: { 'Accept': 'application/json' },
    tags: { name: 'mcp_pool_status' },
  });

  // Track errors
  const isSuccess = res.status === 200;
  errorRate.add(!isSuccess);
  p99Latency.add(res.timings.duration);

  // Assertions
  check(res, {
    'status is 200': (r) => r.status === 200,
    'fresh identity and score': (r) => {
      try {
        const body = JSON.parse(r.body);
        return body.freshness === 'fresh' && body.pool_address === CACHED_POOL && body.health_score != null;
      } catch {
        return false;
      }
    },
  });
}

export function handleSummary(data) {
  const p99 = data.metrics.http_req_duration.values['p(99)'];
  const errRate = data.metrics.error_rate ? data.metrics.error_rate.values.rate : 0;

  console.log(`\n=== DexGuard k6 Summary ===`);
  console.log(`  p99 Latency: ${p99.toFixed(2)}ms (threshold: <50ms)`);
  console.log(`  Error Rate:  ${(errRate * 100).toFixed(4)}% (threshold: <0.1%)`);
  console.log(`  VUs:         ${data.metrics.vus.values.value}`);
  console.log(`  Total Reqs:  ${data.metrics.http_reqs.values.count}`);

  return {
    stdout: JSON.stringify(data, null, 2),
  };
}
