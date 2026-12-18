/**
 * RexCheck MCP Server
 *
 * Transport: stdio. Tools read the Rails assessment API.
 * When Rails is unreachable, the server reports unavailable. It does not invent
 * a fresh recommendation. Static sample output exists only when
 * REXCHECK_MCP_DEMO=1, and that sample is labelled and non-actionable.
 */

import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { pathToFileURL } from "node:url";
import { z } from "zod";

const DEMO_POOL = {
  demo: true,
  freshness: "unavailable",
  label: "DEMO SAMPLE — not a live assessment",
  pool_address: "0xdemo000000000000000000000000000000000001",
  network: "eth",
  status: "UNKNOWN",
  health_score: null,
  recommendation: null,
  flags: [],
  observed_at: null,
  expires_at: null,
};

const DEMO_TOKEN = {
  demo: true,
  freshness: "unavailable",
  label: "DEMO SAMPLE — not a live assessment",
  symbol: "DEMO",
  match: "symbol_search",
  pool_count: 1,
  eligible_count: 0,
  excluded_count: 1,
  coverage: "none",
  avg_health_score: null,
  min_health_score: null,
  max_health_score: null,
  overall_status: "UNKNOWN",
  recommendation: null,
  flags: [],
  networks: [],
  pools: [
    {
      pool_address: DEMO_POOL.pool_address,
      network: "eth",
      pair: "DEMO/USDC",
      freshness: "unavailable",
      health_score: null,
      status: "UNKNOWN",
      recommendation: null,
      flags: [],
    },
  ],
};

export function formatRecommendation(value) {
  if (typeof value !== "string" || value.length === 0) return "none";
  return value.replace(/_/g, " ");
}

export function formatPoolStatus(data) {
  const score = data.health_score == null ? "n/a" : `${data.health_score}/100`;
  const flags = Array.isArray(data.flags) ? data.flags : [];
  const lines = [
    data.demo ? "DEMO SAMPLE — not a live assessment" : null,
    `Pool: ${data.pool_address ?? "unknown"}`,
    `Network: ${data.network ?? "unknown"}`,
    `Freshness: ${data.freshness ?? "unavailable"}`,
    `Status: ${data.status ?? "UNKNOWN"}  |  Health Score: ${score}`,
    `Recommendation: ${formatRecommendation(data.recommendation)}`,
    flags.length ? `Flags: ${flags.join(", ")}` : null,
  ].filter(Boolean);
  return lines.join("\n");
}

export function formatAnalysis(data) {
  const pools = Array.isArray(data.pools) ? data.pools : [];
  const flags = Array.isArray(data.flags) ? data.flags : [];
  const networks = Array.isArray(data.networks) ? data.networks : [];
  const poolLines = pools
    .map((pool) => {
      const poolFlags = Array.isArray(pool.flags) ? pool.flags : [];
      const score = pool.health_score == null ? "n/a" : pool.health_score;
      return `  • ${pool.pair ?? pool.pool_address} [${String(pool.network ?? "").toUpperCase()}] — Freshness: ${pool.freshness ?? "unavailable"} — Score: ${score} (${pool.status ?? "UNKNOWN"})${poolFlags.length ? " — Flags: " + poolFlags.join(", ") : ""}`;
    })
    .join("\n");

  return [
    data.demo ? "DEMO SAMPLE — not a live assessment" : null,
    `Token: ${data.symbol ?? "unknown"}`,
    `Freshness: ${data.freshness ?? "unavailable"}  |  Coverage: ${data.coverage ?? "none"}`,
    `Eligible: ${data.eligible_count ?? 0}  Excluded: ${data.excluded_count ?? 0}  Pools: ${data.pool_count ?? pools.length}`,
    `Overall Status: ${data.overall_status ?? "UNKNOWN"}  |  Avg Health Score: ${data.avg_health_score ?? "n/a"}`,
    `Recommendation: ${formatRecommendation(data.recommendation)}`,
    `Networks: ${networks.join(", ") || "none"}`,
    poolLines ? `Pools:\n${poolLines}` : "Pools: none",
    flags.length ? `Risk Flags: ${flags.join(", ")}` : null,
  ]
    .filter(Boolean)
    .join("\n");
}

function toolResult(text, data, isError = false) {
  return {
    isError,
    content: [
      { type: "text", text },
      { type: "text", text: JSON.stringify(data, null, 2) },
    ],
  };
}

function unavailable(detail) {
  const data = {
    freshness: "unavailable",
    demo: false,
    status: "UNKNOWN",
    health_score: null,
    recommendation: null,
    flags: [],
    error: detail,
  };
  return toolResult("Rails is unreachable. No current assessment is available.", data, true);
}

export function createMcpServer({ fetchImpl, env = process.env } = {}) {
  const railsApiUrl = env.RAILS_API_URL ?? "http://localhost:3000";
  const demoMode = env.REXCHECK_MCP_DEMO === "1";

  async function fetchRails(path) {
    if (fetchImpl) return fetchImpl(path);
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 5000);
    try {
      const res = await fetch(`${railsApiUrl}${path}`, {
        headers: { Accept: "application/json" },
        signal: controller.signal,
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) return { ok: false, status: res.status, data };
      return { ok: true, status: res.status, data };
    } catch (err) {
      return { ok: false, error: err.name === "AbortError" ? "timeout" : err.message };
    } finally {
      clearTimeout(timeout);
    }
  }

  const server = new McpServer({ name: "rexcheck", version: "1.1.0" });

  server.tool(
    "analyze_token",
    "Analyze pools matching a token symbol. The symbol is a search term, not a unique asset id. Only fresh pools support a current recommendation.",
    {
      symbol: z.string().min(1).max(20),
      network: z.string().optional(),
    },
    async ({ symbol, network }) => {
      const query = new URLSearchParams({ symbol });
      if (network) query.set("network", network);
      const result = await fetchRails(`/api/v1/mcp/token_analysis?${query.toString()}`);
      if (result.ok) return toolResult(formatAnalysis(result.data), result.data);
      if (result.status === 400 || result.status === 404) {
        return toolResult(result.data?.error ?? "Request failed", result.data ?? { error: "request_failed" }, true);
      }
      if (demoMode) {
        const sample = { ...DEMO_TOKEN, symbol: symbol.toUpperCase() };
        return toolResult(formatAnalysis(sample), sample);
      }
      return unavailable(result.error ?? "rails_unreachable");
    }
  );

  server.tool(
    "get_pool_status",
    "Get the current assessment for one pool identified by address and network.",
    {
      address: z.string().min(10),
      network: z.string().min(2),
    },
    async ({ address, network }) => {
      const query = new URLSearchParams({ address, network });
      const result = await fetchRails(`/api/v1/mcp/pool_status?${query.toString()}`);
      if (result.ok) return toolResult(formatPoolStatus(result.data), result.data);
      if (result.status === 400 || result.status === 404) {
        return toolResult(result.data?.error ?? "Request failed", { ...result.data, network, pool_address: address }, true);
      }
      if (demoMode) {
        const sample = { ...DEMO_POOL, pool_address: address, network };
        return toolResult(formatPoolStatus(sample), sample);
      }
      return unavailable(result.error ?? "rails_unreachable");
    }
  );

  server.tool(
    "list_tokens",
    "List token symbols currently stored by RexCheck. Symbols are search terms.",
    { network: z.string().optional() },
    async ({ network } = {}) => {
      const query = network ? `?network=${encodeURIComponent(network)}` : "";
      const result = await fetchRails(`/api/v1/mcp/list_tokens${query}`);
      if (result.ok && Array.isArray(result.data?.tokens)) {
        const lines = result.data.tokens
          .map((token) => `  • ${String(token.symbol).padEnd(6)} — Pools: ${token.pool_count} [${(token.networks ?? []).join(", ")}]`)
          .join("\n");
        return toolResult(`Tracked symbols (${result.data.token_count}) — symbol search, not asset ids:\n${lines}`, result.data);
      }
      if (demoMode) {
        const sample = { demo: true, freshness: "unavailable", label: "DEMO SAMPLE — not a live assessment", token_count: 1, tokens: [{ symbol: "DEMO", networks: ["eth"], pool_count: 0 }] };
        return toolResult("DEMO SAMPLE — not a live assessment\n  • DEMO", sample);
      }
      return unavailable(result.error ?? "rails_unreachable");
    }
  );

  server.tool(
    "ping",
    "Check MCP and Rails reachability. Offline does not imply a tradable assessment.",
    {},
    async () => {
      const check = await fetchRails("/up");
      const data = {
        mcp: "up",
        rails: check.ok ? "reachable" : "unreachable",
        freshness: check.ok ? null : "unavailable",
        recommendation: null,
      };
      const text = check.ok
        ? "rexcheck MCP is running. Rails backend is reachable."
        : "rexcheck MCP is running. Rails backend is unreachable. No current assessment is available.";
      return toolResult(text, data, !check.ok);
    }
  );

  return server;
}

const isDirectRun = process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (isDirectRun) {
  const server = createMcpServer();
  await server.connect(new StdioServerTransport());
}
