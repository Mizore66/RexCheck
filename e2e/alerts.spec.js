import { execFile, execFileSync } from "node:child_process"
import crypto from "node:crypto"
import fs from "node:fs"
import http from "node:http"
import path from "node:path"
import { expect, test } from "@playwright/test"

// Rug and liquidity alerts in the browser: the pool page's history chart, a
// webhook subscription, and an alert that arrives live on open pages and at
// the subscriber. All data is synthetic, on the e2e clock (12:01:59 UTC).

const root = process.cwd()
const shots = path.join(root, "tmp", "reviewer")
const network = "base"
const address = "0xe2eRugPool0000000000000000000000000000001"
const poolPath = `/pools/${network}/${address}`

function railsEnv() {
  return {
    ...process.env,
    RAILS_ENV: "development",
    REXCHECK_E2E_CLOCK: "1",
    REXCHECK_FRESHNESS_TTL_SECONDS: "120",
    REXCHECK_WEBHOOK_ALLOW_PRIVATE: "1",
    DATABASE_NAME: process.env.DATABASE_NAME || "rexcheck_e2e",
    SECRET_KEY_BASE: process.env.SECRET_KEY_BASE || "e2e_secret_key_base_not_for_production",
  }
}

function rails(script) {
  execFileSync("bundle", ["exec", "rails", "runner", script], { cwd: root, stdio: "pipe", env: railsEnv() })
}

// Asynchronous, so this process's webhook receiver can answer while the
// runner delivers to it.
function railsAsync(script) {
  return new Promise((resolve, reject) => {
    execFile("bundle", ["exec", "rails", "runner", script], { cwd: root, env: railsEnv() }, (error, stdout, stderr) => {
      if (error) reject(new Error(`${error.message}\n${stderr}`))
      else resolve(stdout)
    })
  })
}

// A webhook receiver that keeps every request it gets.
async function startReceiver() {
  const received = []
  const server = http.createServer((req, res) => {
    let body = ""
    req.on("data", (chunk) => { body += chunk })
    req.on("end", () => {
      received.push({ headers: req.headers, body })
      res.writeHead(204)
      res.end()
    })
  })
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve))
  return { server, received, url: `http://127.0.0.1:${server.address().port}/rexcheck` }
}

function verify(secret, { headers, body }) {
  const expected = "sha256=" + crypto.createHmac("sha256", secret).update(`${headers["x-rexcheck-timestamp"]}.${body}`).digest("hex")
  return expected === headers["x-rexcheck-signature"]
}

test.beforeEach(() => {
  fs.mkdirSync(shots, { recursive: true })
  fs.writeFileSync(path.join(root, "tmp", "e2e_clock"), "2026-06-01T12:01:59Z\n")
  rails("script/e2e_alerts_seed.rb")
})

test("pool page draws the history chart and reads it with pointer and keyboard", async ({ page }) => {
  await page.clock.install({ time: new Date("2026-06-01T12:01:59Z") })
  await page.setViewportSize({ width: 1280, height: 900 })
  await page.goto(poolPath)

  await expect(page.locator("#pool-title")).toHaveText("RUG / WETH")
  await expect(page.getByTestId("pool-summary")).toHaveAttribute("data-freshness", "fresh")
  const chart = page.locator("[data-controller='history-chart']")
  await expect(chart.locator("svg .history__panel")).toHaveCount(3)
  await expect(chart.locator(".history__panel[data-panel='score'] .history__ref")).toHaveCount(2)
  await expect(page.getByTestId("history-marker")).toHaveCount(0)

  const box = await chart.boundingBox()
  await page.mouse.move(box.x + box.width - 30, box.y + 120)
  const tip = chart.locator(".history__tip")
  await expect(tip).toBeVisible()
  await expect(tip).toContainText("2026-06-01 12:01:00 UTC")
  await expect(tip).toContainText("Health score")
  await expect(tip).toContainText("$250K")

  await chart.focus()
  await page.keyboard.press("Home")
  await expect(tip).toContainText("2026-06-01 11:01:00 UTC")

  await page.getByText("Show the readings as a table").click()
  await expect(page.getByTestId("history-table").locator("tbody tr")).toHaveCount(13)
  await page.screenshot({ path: path.join(shots, "alerts-pool-light.png"), fullPage: true })
})

test("subscribe by webhook, then a rug alert arrives live and at the receiver", async ({ page, browser }) => {
  const receiver = await startReceiver()
  try {
    await page.clock.install({ time: new Date("2026-06-01T12:01:59Z") })
    await page.setViewportSize({ width: 1280, height: 900 })
    await page.goto(poolPath)

    // Telegram is offered but switched off: no bot token on this server.
    await expect(page.locator("input[value='telegram']")).toBeDisabled()
    await expect(page.getByText("Not set up on this server yet")).toBeVisible()

    await page.getByLabel("Webhook URL").fill(receiver.url)
    await page.getByRole("button", { name: "Subscribe" }).click()
    await expect(page.getByTestId("flash")).toContainText("Subscribed")
    await expect(page.getByTestId("subscription-status")).toContainText("Active")
    const manageUrl = page.url()

    await page.getByText("Signing secret").click()
    const secret = (await page.getByTestId("signing-secret").textContent()).trim()
    expect(secret).toMatch(/^[0-9a-f]{64}$/)

    // The test button posts a signed sample at once.
    await page.getByRole("button", { name: "Send a test alert" }).click()
    await expect(page.getByTestId("flash")).toContainText("Test alert sent")
    expect(receiver.received).toHaveLength(1)
    expect(verify(secret, receiver.received[0])).toBe(true)
    expect(JSON.parse(receiver.received[0].body).alert.title).toBe("Test alert")

    // Open the dashboard and the pool page, then pull the liquidity.
    const dashboard = await browser.newPage()
    await dashboard.clock.install({ time: new Date("2026-06-01T12:01:59Z") })
    await dashboard.goto("/board")
    await expect(dashboard.getByTestId("dashboard-alerts")).toContainText("No alerts yet")
    await page.goto(poolPath)
    await expect(page.locator("[data-controller='history-chart'] svg")).toBeVisible()
    // Turbo stream subscriptions must be connected before the alert fires.
    await expect(page.locator("turbo-cable-stream-source[connected]")).not.toHaveCount(0)
    await expect(dashboard.locator("turbo-cable-stream-source[connected]")).not.toHaveCount(0)

    await railsAsync("script/e2e_alerts_fire.rb")

    const feedItem = dashboard.locator("[data-testid='alert-feed'] [data-testid='alert-item'][data-alert-kind='liquidity_drop']")
    await expect(feedItem).toBeVisible()
    await expect(feedItem).toContainText("Liquidity pulled")
    await expect(feedItem).toContainText("RUG / WETH")
    await expect(feedItem.locator(".pill")).toHaveAttribute("data-tone", "danger")
    await expect(dashboard.locator("[data-testid='alert-feed'] [data-alert-kind='price_move']")).toContainText("Price crashing")
    await dashboard.screenshot({ path: path.join(shots, "alerts-dashboard.png") })

    // The pool page gets the alerts and a redrawn chart with markers.
    await expect(page.getByTestId("pool-alerts").getByTestId("alert-item")).toHaveCount(3)
    await expect(page.getByTestId("history-marker")).toHaveCount(3)
    await expect(page.locator("[data-testid='pool-history']")).toHaveAttribute("data-points", "14")

    // The subscriber got the real alerts, signed.
    await expect.poll(() => receiver.received.length).toBe(4)
    const kinds = receiver.received.slice(1).map((r) => JSON.parse(r.body).alert.kind).sort()
    expect(kinds).toEqual(["health_downgrade", "liquidity_drop", "price_move"])
    receiver.received.forEach((request) => expect(verify(secret, request)).toBe(true))

    await page.goto(manageUrl)
    await expect(page.locator(".alert-item .pill", { hasText: "Delivered" })).toHaveCount(3)
    await dashboard.close()
  } finally {
    receiver.server.close()
  }
})

test("alert UI in dark mode uses the dark tokens, and the alerts page filters", async ({ page }) => {
  rails("script/e2e_alerts_fire.rb")
  await page.emulateMedia({ colorScheme: "dark" })
  await page.clock.install({ time: new Date("2026-06-01T12:01:59Z") })
  await page.setViewportSize({ width: 1280, height: 900 })
  await page.goto(poolPath)

  const darkLine = await page.locator(".history__panel[data-panel='liquidity'] .history__line").evaluate((el) => getComputedStyle(el).stroke)
  // Sections sit straight on the ground, so the ground carries the dark token.
  const darkGround = await page.locator("html").evaluate((el) => getComputedStyle(el).backgroundColor)
  expect(darkGround).toBe("rgb(10, 14, 51)")
  await page.screenshot({ path: path.join(shots, "alerts-pool-dark.png"), fullPage: true })

  // The toggle switches to light; the chart redraws in the light ink.
  await page.locator(".theme-toggle").click()
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
  const lightLine = await page.locator(".history__panel[data-panel='liquidity'] .history__line").evaluate((el) => getComputedStyle(el).stroke)
  expect(lightLine).toBe("rgb(31, 43, 219)")
  expect(darkLine).not.toBe(lightLine)

  await page.goto("/alerts")
  await expect(page.getByTestId("alert-item")).toHaveCount(3)
  await page.getByRole("link", { name: "Warning", exact: true }).click()
  await expect(page.getByTestId("alert-item")).toHaveCount(0)
  await page.getByRole("link", { name: "Critical", exact: true }).click()
  await expect(page.getByTestId("alert-item")).toHaveCount(3)

  // Narrow screens stack each alert.
  await page.setViewportSize({ width: 390, height: 800 })
  await expect(page.getByTestId("alert-item").first()).toBeVisible()
  await page.screenshot({ path: path.join(shots, "alerts-narrow.png"), fullPage: true })
})
