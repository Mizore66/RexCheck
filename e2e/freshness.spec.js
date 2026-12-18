import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { expect, test } from "@playwright/test";

const root = process.cwd();
const clockPath = path.join(root, "tmp", "e2e_clock");
const shots = path.join(root, "tmp", "reviewer");
const address = "0xgolden00000000000000000000000000000001";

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
  await page.screenshot({ path: path.join(shots, "stale.png") });

  const stale = await request.get(`/api/v1/mcp/pool_status?address=${address}&network=eth`);
  const staleBody = await stale.json();
  expect(staleBody.freshness).toBe("stale");
  expect(staleBody.recommendation).toBeNull();
  expect(staleBody.observed_at).toBe("2026-06-01T12:00:00Z");

  const aggregate = await request.get("/api/v1/mcp/token_analysis?symbol=GOLD");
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

test("narrow viewport shows the same stale state as text", async ({ page }) => {
  await page.clock.install({ time: new Date("2026-06-01T12:02:00Z") });
  writeClock("2026-06-01T12:02:00Z");
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto("/");
  await expect(page.getByTestId("pool-cards-live")).toBeVisible();
  await expect(page.getByTestId("pool-card-live").filter({ hasText: address }).filter({ hasText: "eth" }).first()).toContainText("STALE");
  await expect(page.getByTestId("pool-card-live").filter({ hasText: "Golden Missing" })).toContainText("NO DATA");
  await page.screenshot({ path: path.join(shots, "narrow.png") });
});
