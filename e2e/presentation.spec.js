import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { expect, test } from "@playwright/test";

test.use({ video: "on", screenshot: "off" });

const root = process.cwd();
const fixtures = JSON.parse(fs.readFileSync(path.join(root, "test/fixtures/main_fixtures.json"), "utf8"));
const freshPool = fixtures.pools.fresh_eth;
const stalePool = fixtures.pools.stale;
const missingPool = fixtures.pools.unavailable;
const shots = path.join(root, "tmp/presentation");
const holdMs = 6000;

function writeClock(stamp) {
  fs.mkdirSync(path.join(root, "tmp"), { recursive: true });
  fs.writeFileSync(path.join(root, "tmp/e2e_clock"), `${stamp}\n`);
}

function rails(script) {
  execFileSync("bundle", ["exec", "rails", "runner", script], {
    cwd: root,
    env: {
      ...process.env,
      RAILS_ENV: "development",
      REXCHECK_E2E_CLOCK: "1",
      REXCHECK_FRESHNESS_TTL_SECONDS: "120",
      DATABASE_NAME: process.env.DATABASE_NAME || "rexcheck_e2e",
      SECRET_KEY_BASE: process.env.SECRET_KEY_BASE || "e2e_secret_key_base_not_for_production",
    },
    stdio: "pipe",
  });
}

// Rows and cards are found by their identity, network plus address, which
// lives in data-pool-key. The page itself no longer prints raw addresses.
function pool(page, testId, network, poolAddress) {
  return page.locator(`[data-testid='${testId}'][data-pool-key='${network}:${poolAddress}']`);
}

async function shot(page, name) {
  await page.screenshot({ path: path.join(shots, name) });
}

test.beforeAll(() => {
  fs.mkdirSync(shots, { recursive: true });
  writeClock(fixtures.times.open);
  rails("script/seed_presentation.rb");
});

test("reviewer demo of expiry, recovery, and the token page", async ({ page }) => {
  test.setTimeout(150_000);
  const address = freshPool.address;
  await page.clock.install({ time: new Date(fixtures.times.open) });
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto("/board");
  const freshRow = pool(page, "pool-live", "eth", address);
  await expect(freshRow.first()).toContainText("SAFE");
  await expect(freshRow.getByTestId("demo-label")).toBeVisible();
  await freshRow.first().scrollIntoViewIfNeeded();
  await shot(page, "desktop-fresh.png");
  await page.waitForTimeout(holdMs);

  await pool(page, "pool-live", missingPool.network, missingPool.address).first().scrollIntoViewIfNeeded();
  await expect(pool(page, "pool-live", missingPool.network, missingPool.address).first()).toContainText("NO DATA");
  await shot(page, "desktop-unavailable.png");
  await page.waitForTimeout(holdMs);

  const freshUrl = `/api/v1/mcp/pool_status?address=${address}&network=eth`;
  await page.goto(freshUrl);
  await expect(page.locator("body")).toContainText('"freshness":"fresh"');
  await expect(page.locator("body")).toContainText('"recommendation":null');
  await page.waitForTimeout(holdMs);
  await page.clock.setFixedTime(new Date(fixtures.times.open));
  await page.goto("/board");
  await expect(freshRow.first()).toContainText("SAFE");

  writeClock(fixtures.times.fresh_expires_at);
  await page.clock.setSystemTime(new Date(fixtures.times.fresh_expires_at));
  await expect(freshRow.first()).toContainText("STALE");
  await expect(freshRow.first()).not.toContainText("TRADE");
  await freshRow.first().scrollIntoViewIfNeeded();
  await shot(page, "desktop-stale.png");
  const heatmap = page.locator(`[data-pool-key="eth:${address}"][data-surface="heatmap"]`);
  await heatmap.scrollIntoViewIfNeeded();
  await expect(heatmap).toHaveAttribute("data-freshness", "stale");
  await page.locator("#heatmap_grid").screenshot({ path: path.join(shots, "desktop-heatmap-stale.png") });
  await page.waitForTimeout(holdMs);

  await page.setViewportSize({ width: 390, height: 844 });
  const mobileCard = pool(page, "pool-card-live", "eth", address);
  await expect(mobileCard.first()).toContainText("STALE");
  await mobileCard.first().scrollIntoViewIfNeeded();
  await mobileCard.first().screenshot({ path: path.join(shots, "mobile-card-stale.png") });
  await page.locator("#heatmap_grid").screenshot({ path: path.join(shots, "mobile-heatmap-stale.png") });
  await shot(page, "mobile-stale.png");
  await page.waitForTimeout(holdMs);

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(freshUrl);
  await expect(page.locator("body")).toContainText('"freshness":"stale"');
  await expect(page.locator("body")).toContainText('"recommendation":null');
  await page.waitForTimeout(holdMs);

  writeClock(fixtures.times.open);
  await page.clock.setFixedTime(new Date(fixtures.times.open));
  await page.goto("/analyze?symbol=FIX");
  await expect(page.getByTestId("token-coverage")).toContainText("Partial coverage");
  await expect(page.getByTestId("token-recommendation")).toHaveText("No current recommendation");
  await shot(page, "token-partial.png");
  await page.waitForTimeout(holdMs);

  writeClock(fixtures.times.solana_expires_at);
  await page.clock.setSystemTime(new Date(fixtures.times.solana_expires_at));
  await expect(page.getByTestId("token-coverage")).toContainText("No current assessment");
  await shot(page, "token-none.png");
  await page.waitForTimeout(holdMs);

  writeClock(fixtures.times.recover_observed_at);
  rails("script/e2e_recover_all.rb");
  await page.clock.setSystemTime(new Date(fixtures.times.recover_observed_at));
  await expect(page.getByTestId("token-coverage")).toContainText("3 of 3");
  await expect(page.getByTestId("token-recommendation")).toContainText("TRADE WITH CAUTION");
  await shot(page, "token-fresh.png");
  await page.waitForTimeout(holdMs);

  await page.goto("/board");
  await expect(freshRow.first()).toContainText("SAFE");
  await shot(page, "desktop-recovered.png");
  await page.setViewportSize({ width: 390, height: 844 });
  await expect(mobileCard.first()).toContainText("SAFE");
  await shot(page, "mobile-recovered.png");
  await page.waitForTimeout(holdMs);
});
