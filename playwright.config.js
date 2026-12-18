import { defineConfig } from "@playwright/test";

const port = process.env.E2E_PORT || "3100";

export default defineConfig({
  testDir: "./e2e",
  retries: 0,
  workers: 1,
  timeout: 60_000,
  outputDir: "tmp/playwright-results",
  use: {
    baseURL: `http://127.0.0.1:${port}`,
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
    video: "retain-on-failure",
  },
  webServer: {
    command: process.env.E2E_SERVER_COMMAND || "bash bin/e2e_server",
    url: `http://127.0.0.1:${port}/up`,
    reuseExistingServer: process.env.E2E_REUSE_SERVER === "1",
    timeout: 180_000,
    env: {
      ...process.env,
      RAILS_ENV: "development",
      REXCHECK_E2E_CLOCK: "1",
      REXCHECK_FRESHNESS_TTL_SECONDS: "120",
      DATABASE_NAME: process.env.DATABASE_NAME || "rexcheck_e2e",
      PORT: port,
    },
  },
});
