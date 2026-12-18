import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { expect, test } from "@playwright/test";

const root = process.cwd();
const clockPath = path.join(root, "tmp", "e2e_clock");
const shots = path.join(root, "tmp", "reviewer");
const fixtures = JSON.parse(fs.readFileSync(path.join(root, "test/fixtures/main_fixtures.json"), "utf8"));
const freshPool = fixtures.pools.fresh_eth;
const address = freshPool.address;
const stalePool = fixtures.pools.stale;
const missingPool = fixtures.pools.unavailable;
const demoPool = fixtures.pools.demo;
const newPool = fixtures.pools.newcomer;

function writeClock(stamp) {
  fs.mkdirSync(path.dirname(clockPath), { recursive: true });
  fs.writeFileSync(clockPath, `${stamp}\n`);
}

function rails(script) {
  const env = {
    ...process.env,
    RAILS_ENV: "development",
    REXCHECK_E2E_CLOCK: "1",
    REXCHECK_FRESHNESS_TTL_SECONDS: "120",
    DATABASE_NAME: process.env.DATABASE_NAME || "rexcheck_e2e",
    SECRET_KEY_BASE: process.env.SECRET_KEY_BASE || "e2e_secret_key_base_not_for_production",
  };
  const container = process.env.REXCHECK_E2E_CONTAINER;
  if (container) {
    execFileSync("docker", ["exec", container, "bundle", "exec", "rails", "runner", script], {
      cwd: root,
      env,
      stdio: "pipe",
    });
    return;
  }
  execFileSync("bundle", ["exec", "rails", "runner", script], {
    cwd: root,
    env,
    stdio: "pipe",
  });
}

test.beforeEach(() => {
  fs.mkdirSync(shots, { recursive: true });
  writeClock("2026-06-01T12:01:59Z");
  rails("script/e2e_reset.rb");
});

test("open page expires without a reload and recovers from a real update", async ({ page, request }) => {
  await page.clock.install({ time: new Date("2026-06-01T12:01:59Z") });
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto("/");
  const ethRow = page.getByTestId("pool-live").filter({ hasText: address }).filter({ hasText: "eth" });
  await expect(ethRow.first()).toContainText("SAFE");
  await page.screenshot({ path: path.join(shots, "fresh.png") });

  const fresh = await request.get(`/api/v1/mcp/pool_status?address=${address}&network=eth`);
  expect(fresh.ok()).toBeTruthy();
  const freshBody = await fresh.json();
  expect(freshBody.freshness).toBe("fresh");
  expect(freshBody.recommendation).toBe("TRADE_WITH_CAUTION");

  writeClock("2026-06-01T12:02:00Z");
  rails("script/e2e_fail_refresh.rb");
  await page.clock.setSystemTime(new Date("2026-06-01T12:02:00Z"));
  await expect(ethRow.first()).toContainText("STALE");
  await expect(page.locator("[data-surface='heatmap'][data-pool-key='eth:" + address + "']")).toHaveAttribute("data-freshness", "stale");
  const counted = await page.evaluate(() => {
    const manifest = JSON.parse(document.getElementById("assessment-manifest").textContent);
    return {
      manifest: String(manifest.filter((row) => row.freshness === "stale").length),
      shown: document.querySelector("[data-count='stale']").textContent,
    };
  });
  expect(counted.shown).toBe(counted.manifest);
  await page.locator("#tab-popular").click();
  await expect(page.locator("[data-pool-key='eth:" + address + "'][data-testid='pool-popular']").first()).toContainText("STALE");
  await page.locator("#tab-live").click();
  await page.screenshot({ path: path.join(shots, "stale.png") });

  const stale = await request.get(`/api/v1/mcp/pool_status?address=${address}&network=eth`);
  const staleBody = await stale.json();
  expect(staleBody.freshness).toBe("stale");
  expect(staleBody.recommendation).toBeNull();
  expect(staleBody.observed_at).toBe("2026-06-01T12:00:00Z");

  const aggregate = await request.get("/api/v1/mcp/token_analysis?symbol=OLD");
  const aggregateBody = await aggregate.json();
  expect(aggregateBody.eligible_count).toBe(0);
  expect(aggregateBody.recommendation).toBeNull();

  writeClock("2026-06-01T12:02:10Z");
  rails("script/e2e_recover.rb");
  await page.clock.setSystemTime(new Date("2026-06-01T12:02:10Z"));
  await expect(ethRow.first()).toContainText("SAFE");
  await page.screenshot({ path: path.join(shots, "recovered.png") });

  const restored = await request.get(`/api/v1/mcp/pool_status?address=${address}&network=eth`);
  const restoredBody = await restored.json();
  expect(restoredBody.freshness).toBe("fresh");
  expect(restoredBody.observed_at).toBe("2026-06-01T12:02:10Z");
  expect(restoredBody.health_score).toBe(88);

  rails("script/e2e_late.rb");
  await expect(ethRow.first()).toContainText("SAFE");
  const afterLate = await request.get(`/api/v1/mcp/pool_status?address=${address}&network=eth`);
  expect((await afterLate.json()).observed_at).toBe("2026-06-01T12:02:10Z");
});

test("token page goes partial, then none, then fresh without a reload", async ({ page }) => {
  rails("script/e2e_stagger.rb");
  await page.clock.install({ time: new Date("2026-06-01T12:01:59Z") });
  await page.goto("/analyze?symbol=FIX");
  await expect(page.getByTestId("token-coverage")).toContainText("Partial coverage");
  await expect(page.getByTestId("token-recommendation")).toContainText("TRADE WITH CAUTION");

  const ethCard = page.locator("[data-testid='analyze-pool']").filter({ hasText: address }).filter({ hasText: "ETH" });
  writeClock("2026-06-01T12:02:00Z");
  await page.clock.setSystemTime(new Date("2026-06-01T12:02:00Z"));
  await expect(ethCard.first()).toContainText("STALE");
  await expect(page.getByTestId("token-coverage")).toContainText("1 of 3");
  await expect(page.getByTestId("token-coverage")).toContainText("Partial coverage");

  writeClock("2026-06-01T12:03:00Z");
  await page.clock.setSystemTime(new Date("2026-06-01T12:03:00Z"));
  await expect(page.getByTestId("token-coverage")).toContainText("No current assessment");
  await expect(page.getByTestId("token-recommendation")).toHaveText("No current recommendation");

  writeClock("2026-06-01T12:03:10Z");
  rails("script/e2e_recover_all.rb");
  await page.clock.setSystemTime(new Date("2026-06-01T12:03:10Z"));
  await expect(page.getByTestId("token-coverage")).toContainText("3 of 3");
  await expect(page.getByTestId("token-coverage")).not.toContainText("Partial");
  await expect(page.getByTestId("token-recommendation")).toContainText("TRADE WITH CAUTION");
});

test("a missed broadcast is picked up when the page reconnects", async ({ page }) => {
  await page.clock.install({ time: new Date("2026-06-01T12:02:00Z") });
  writeClock("2026-06-01T12:02:00Z");
  await page.routeWebSocket(/cable/, (socket) => socket.close());
  await page.goto("/");
  const ethRow = page.getByTestId("pool-live").filter({ hasText: address }).filter({ hasText: "eth" });
  await expect(ethRow.first()).toContainText("STALE");
  writeClock("2026-06-01T12:02:10Z");
  rails("script/e2e_recover.rb");
  await expect(ethRow.first()).toContainText("STALE");
  await page.unrouteAll({ behavior: "ignoreErrors" });
  await page.clock.setSystemTime(new Date("2026-06-01T12:02:10Z"));
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await expect(ethRow.first()).toContainText("SAFE");
});

test("main fixtures show fresh, stale, unavailable, demo, and a new pool", async ({ page, request }) => {
  await page.clock.install({ time: new Date(fixtures.times.open) });
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto("/");

  const freshRow = page.getByTestId("pool-live").filter({ hasText: address }).filter({ hasText: "eth" });
  await expect(freshRow.first()).toContainText("SAFE");
  await expect(page.getByTestId("pool-live").filter({ hasText: stalePool.address }).first()).toContainText("STALE");
  await expect(page.getByTestId("pool-live").filter({ hasText: missingPool.address }).first()).toContainText("NO DATA");
  await expect(page.getByTestId("pool-live").filter({ hasText: demoPool.address }).getByTestId("demo-label")).toBeVisible();
  const solRow = page.getByTestId("pool-live").filter({ hasText: address }).filter({ hasText: "solana" });
  await expect(solRow.first()).toBeVisible();

  const demo = await request.get(`/api/v1/mcp/pool_status?address=${demoPool.address}&network=${demoPool.network}`);
  expect((await demo.json()).recommendation).toBeNull();
  const stale = await request.get(`/api/v1/mcp/pool_status?address=${stalePool.address}&network=${stalePool.network}`);
  const staleBody = await stale.json();
  expect(staleBody.freshness).toBe("stale");
  expect(staleBody.health_score).toBeNull();
  expect(staleBody.recommendation).toBeNull();
  expect(staleBody.observed_at).toBe(stalePool.observed_at);

  await expect(page.locator(`#heatmap-${newPool.address.replace(/[^A-Za-z0-9]+/g, "_").replace(/^/, "")}`)).toHaveCount(0);
  rails("script/e2e_insert_new.rb");
  const newKey = `${newPool.network}-${newPool.address}`.replace(/[^A-Za-z0-9]+/g, "_");
  await expect(page.locator(`#heatmap-${newKey}`)).toBeVisible();
  await expect(page.locator(`#pool-live-${newKey}`)).toBeVisible();
  await expect(page.locator(`#pool-live-${newKey}`)).toHaveCount(1);

  await page.setViewportSize({ width: 390, height: 844 });
  await expect(page.locator(`#pool-card-live-${newKey}`)).toBeVisible();
  await expect(page.getByTestId("pool-card-live").filter({ hasText: stalePool.address }).first()).toContainText("STALE");
  await expect(page.getByTestId("pool-card-live").filter({ hasText: demoPool.address }).getByTestId("demo-label")).toBeVisible();
});

test("narrow viewport shows the same stale state as text", async ({ page }) => {
  await page.clock.install({ time: new Date("2026-06-01T12:02:00Z") });
  writeClock("2026-06-01T12:02:00Z");
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto("/");
  await expect(page.getByTestId("pool-cards-live")).toBeVisible();
  await expect(page.getByTestId("pool-card-live").filter({ hasText: address }).filter({ hasText: "eth" }).first()).toContainText("STALE");
  await expect(page.getByTestId("pool-card-live").filter({ hasText: missingPool.name })).toContainText("NO DATA");
  await page.screenshot({ path: path.join(shots, "narrow.png") });
});
