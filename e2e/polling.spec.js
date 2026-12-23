import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { expect, test } from "@playwright/test";

const root = process.cwd();
const shots = path.join(root, "tmp", "reviewer");

function rails(...args) {
  execFileSync("bundle", ["exec", "rails", "runner", "script/e2e_polling.rb", ...args], {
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

test.beforeEach(() => {
  fs.mkdirSync(shots, { recursive: true });
  fs.writeFileSync(path.join(root, "tmp", "e2e_clock"), "2026-06-01T12:01:59Z\n");
  rails("seed");
});

// The status key makes Rails stand down; never leave it for other specs.
test.afterEach(() => rails("clear"));

test("pools show their cadence and the panel follows the scheduler live", async ({ page }) => {
  await page.clock.install({ time: new Date("2026-06-01T12:01:59Z") });
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.goto("/board");

  const busy = page.locator("[data-testid='pool-live'][data-pool-key='eth:0xe2ebusy']");
  const sleepy = page.locator("[data-testid='pool-live'][data-pool-key='eth:0xe2edormant']");
  await expect(busy.getByTestId("cadence")).toHaveText("Checked every 1 min · Busy");
  await expect(sleepy.getByTestId("cadence")).toHaveText("Checked every 30 min · Dormant");

  // A busy reading observed a minute ago has about a minute left of its
  // 2-minute e2e TTL; the dormant one keeps 31 of its 32 minutes.
  await expect(sleepy).toHaveAttribute("data-freshness", "fresh");
  await expect(sleepy.locator("[data-field='countdown']")).toHaveText(/^3[01]:\d\d$/);

  await busy.screenshot({ path: path.join(shots, "polling-row.png") });
  await expect(page.getByTestId("band-cadence")).toContainText("from every 1 min for busy pools to every 30 min for dormant ones");
  const panel = page.locator("turbo-frame#polling");
  await expect(panel.getByTestId("polling-calls")).toHaveText("2");

  // The frame reloads itself every 15 seconds.
  rails("status", "4");
  await page.clock.runFor(16_000);
  await expect(panel.getByTestId("polling-calls")).toHaveText("4");

  await panel.scrollIntoViewIfNeeded();
  await page.screenshot({ path: path.join(shots, "polling-light.png"), fullPage: false });
  await page.emulateMedia({ colorScheme: "dark" });
  await page.screenshot({ path: path.join(shots, "polling-dark.png"), fullPage: false });

  // When the worker stops, the panel says Rails has taken over.
  rails("clear");
  await page.clock.runFor(16_000);
  await expect(panel.getByTestId("polling-fallback")).toBeVisible();
});

test("the cadence label fits a narrow card", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto("/board");
  const card = page.locator("[data-testid='pool-card-live'][data-pool-key='eth:0xe2edormant']");
  const label = card.getByTestId("cadence");
  await expect(label).toHaveText("Checked every 30 min · Dormant");
  const fits = await label.evaluate((el) => el.scrollWidth <= el.closest("article").clientWidth);
  expect(fits).toBeTruthy();
});
