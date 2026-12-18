import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { InMemoryTransport } from "@modelcontextprotocol/sdk/inMemory.js";
import { createMcpServer } from "./index.js";

async function callTool(fetchImpl, env, name, args) {
  const server = createMcpServer({ fetchImpl, env });
  const [clientTransport, serverTransport] = InMemoryTransport.createLinkedPair();
  const client = new Client({ name: "rexcheck-test", version: "0" });
  await server.connect(serverTransport);
  await client.connect(clientTransport);
  try {
    return await client.callTool({ name, arguments: args });
  } finally {
    await client.close();
  }
}

function parts(result) {
  const text = result.content.find((item) => item.type === "text" && !item.text.trim().startsWith("{"))?.text
    ?? result.content[0].text;
  const jsonText = [...result.content].reverse().find((item) => item.text.trim().startsWith("{") || item.text.trim().startsWith("["))?.text;
  return { text, json: jsonText ? JSON.parse(jsonText) : null, isError: result.isError };
}

test("get_pool_status text and json agree for a fresh pool", async () => {
  const payload = {
    pool_address: "0xabc123456789abcd",
    network: "eth",
    freshness: "fresh",
    status: "SAFE",
    health_score: 91,
    recommendation: "TRADE_WITH_CAUTION",
    flags: [],
    observed_at: "2026-06-01T12:00:00Z",
    expires_at: "2026-06-01T12:02:00Z",
  };
  const result = await callTool(async () => ({ ok: true, status: 200, data: payload }), {}, "get_pool_status", {
    address: payload.pool_address,
    network: "eth",
  });
  const parsed = parts(result);
  assert.equal(parsed.json.health_score, 91);
  assert.match(parsed.text, /91\/100/);
  assert.match(parsed.text, /TRADE WITH CAUTION/);
  assert.equal(parsed.json.recommendation, "TRADE_WITH_CAUTION");
});

test("stale null recommendation does not crash and stays non-actionable", async () => {
  const payload = {
    pool_address: "0xabc123456789abcd",
    network: "eth",
    freshness: "stale",
    status: "UNKNOWN",
    health_score: null,
    recommendation: null,
    flags: [],
    observed_at: "2026-06-01T12:00:00Z",
  };
  const result = await callTool(async () => ({ ok: true, status: 200, data: payload }), {}, "get_pool_status", {
    address: payload.pool_address,
    network: "eth",
  });
  const parsed = parts(result);
  assert.equal(parsed.json.recommendation, null);
  assert.equal(parsed.json.health_score, null);
  assert.match(parsed.text, /Recommendation: none/);
  assert.doesNotMatch(parsed.text, /TRADE WITH CAUTION|DO NOT TRADE|MONITOR CLOSELY/);
});

test("404 and offline do not become a live recommendation", async () => {
  const missing = await callTool(
    async () => ({ ok: false, status: 404, data: { error: "Pool not found" } }),
    {},
    "get_pool_status",
    { address: "0xabc123456789abcd", network: "eth" }
  );
  assert.equal(missing.isError, true);
  assert.match(parts(missing).text, /Pool not found/);
  assert.doesNotMatch(parts(missing).text, /TRADE WITH CAUTION/);

  const offline = await callTool(async () => ({ ok: false, error: "timeout" }), {}, "get_pool_status", {
    address: "0xabc123456789abcd",
    network: "eth",
  });
  const parsed = parts(offline);
  assert.equal(parsed.isError, true);
  assert.equal(parsed.json.freshness, "unavailable");
  assert.equal(parsed.json.recommendation, null);
  assert.match(parsed.text, /No current assessment/);
});

test("demo mode is explicit and non-actionable", async () => {
  const result = await callTool(async () => ({ ok: false, error: "down" }), { REXCHECK_MCP_DEMO: "1" }, "get_pool_status", {
    address: "0xabc123456789abcd",
    network: "solana",
  });
  const parsed = parts(result);
  assert.equal(parsed.json.demo, true);
  assert.equal(parsed.json.recommendation, null);
  assert.match(parsed.text, /DEMO SAMPLE/);
  assert.doesNotMatch(parsed.text, /TRADE WITH CAUTION|DO NOT TRADE/);
});

test("the same address on two networks stays distinct", async () => {
  const result = await callTool(async (path) => {
    const network = new URL(path, "http://rails.local").searchParams.get("network");
    return {
      ok: true,
      status: 200,
      data: {
        pool_address: "0xabc123456789abcd",
        network,
        freshness: "fresh",
        status: network === "eth" ? "SAFE" : "DANGER",
        health_score: network === "eth" ? 90 : 20,
        recommendation: network === "eth" ? "TRADE_WITH_CAUTION" : "DO_NOT_TRADE",
        flags: [],
      },
    };
  }, {}, "get_pool_status", { address: "0xabc123456789abcd", network: "solana" });
  const parsed = parts(result);
  assert.equal(parsed.json.network, "solana");
  assert.equal(parsed.json.health_score, 20);
  assert.match(parsed.text, /Network: solana/);
  assert.match(parsed.text, /20\/100/);
});

test("main fixture fresh pool keeps its recorded score", async () => {
  const fixtures = JSON.parse(fs.readFileSync(new URL("../test/fixtures/main_fixtures.json", import.meta.url)));
  const pool = fixtures.pools.fresh_eth;
  const result = await callTool(async () => ({
    ok: true,
    status: 200,
    data: {
      pool_address: pool.address,
      network: pool.network,
      freshness: "fresh",
      status: "SAFE",
      health_score: pool.score,
      recommendation: "TRADE_WITH_CAUTION",
      flags: [],
      observed_at: pool.observed_at,
    },
  }), {}, "get_pool_status", { address: pool.address, network: pool.network });
  const parsed = parts(result);
  assert.equal(parsed.json.health_score, pool.score);
  assert.match(parsed.text, new RegExp(`${pool.score}/100`));
});

test("token analysis and ping agree when rails is down", async () => {
  const analysis = await callTool(async () => ({ ok: false, error: "down" }), {}, "analyze_token", { symbol: "ETH" });
  const listed = await callTool(async () => ({ ok: false, error: "down" }), {}, "list_tokens", {});
  const health = await callTool(async () => ({ ok: false, error: "down" }), {}, "ping", {});
  for (const result of [analysis, listed, health]) {
    const parsed = parts(result);
    assert.equal(parsed.json.recommendation ?? null, null);
    assert.doesNotMatch(parsed.text, /TRADE WITH CAUTION|MONITOR CLOSELY|DO NOT TRADE/);
  }
  assert.match(parts(health).text, /unreachable/);
});
