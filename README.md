# rexcheck — Pool Intelligence Sentinel

> Real-time DeFi pool health scoring and risk analysis powered by GeckoTerminal data.

![rexcheck](https://img.shields.io/badge/rexcheck-v1.0.0--sentinel-emerald) ![Rails](https://img.shields.io/badge/Rails-8.0-red) ![Python](https://img.shields.io/badge/Python-3.12-blue) ![Docker](https://img.shields.io/badge/Docker-Compose-blue)

---

## Architecture

rexcheck is a **two-part hybrid system**:

| Component | Tech | Purpose |
|-----------|------|---------|
| **Ingestion Worker** | Python 3.12 + asyncio | Polls GeckoTerminal, stamps a fetch time, pushes observations to Redis |
| **Intelligence Layer** | Rails 8 + Hotwire | Consumes from Redis, calculates Health Score, serves dashboard & MCP API |

```
┌──────────────────┐     ┌─────────┐     ┌──────────────────┐     ┌──────────┐
│  GeckoTerminal   │────▶│  Python │────▶│     Redis        │────▶│  Rails 8 │
│  API (v2)        │     │  Worker │     │  rexcheck:       │     │  Solid   │
│                  │     │  async  │     │  raw_pools       │     │  Queue   │
└──────────────────┘     └─────────┘     └──────────────────┘     └────┬─────┘
                                                                       │
                                              ┌────────────────────────┤
                                              ▼                        ▼
                                         ┌──────────┐          ┌──────────────┐
                                         │ PostgreSQL│          │   Hotwire    │
                                         │ 16       │          │   Dashboard  │
                                         └──────────┘          └──────────────┘
```

## Quick start

See **[RUNNING.md](RUNNING.md)** for prerequisites, Docker and native setups, database preparation, troubleshooting, and optional ML training steps.

Minimal Docker flow:

```bash
cd rexcheck
docker compose up -d
docker compose run --rm web bundle exec rails db:prepare   # retry once if Postgres is slow to accept connections
# optional: docker compose run --rm web bundle exec rails db:seed
# open http://localhost:3000
```

## Current assessments

An observation is current only until `expires_at`. After that, the dashboard, API, and MCP drop the score and the trade recommendation. A known pool with no valid observation shows **No data**. The same address on two networks is two pools.

The default TTL is 180 seconds. See [docs/FRESHNESS.md](docs/FRESHNESS.md) for the JSON of every state, the refresh budget, and why the TTL is not longer.

Local expiry demo, after Postgres, Redis, and `bin/setup`. The seeded rows are synthetic demo data with fixed UTC times, not live market recommendations.

Bash:

```bash
export REXCHECK_FRESHNESS_TTL_SECONDS=120
export REXCHECK_E2E_CLOCK=1
export DATABASE_NAME=rexcheck_presentation
mkdir -p tmp
printf '%s\n' '2026-06-01T12:01:59Z' > tmp/e2e_clock
bundle exec rails db:prepare
bundle exec rails runner script/seed_presentation.rb
bundle exec rails server
```

The same variables work in zsh. In PowerShell, set them with `$env:REXCHECK_FRESHNESS_TTL_SECONDS = "120"` and the other names the same way.

The presentation browser capture, including the passing-run video and the screenshots taken after each assertion, is:

```bash
export DATABASE_NAME=rexcheck_presentation
export REXCHECK_E2E_CLOCK=1
export REXCHECK_FRESHNESS_TTL_SECONDS=120
npx playwright test e2e/presentation.spec.js --retries=0
```

Screenshots and `demo.webm` are written to `tmp/presentation/` and are not committed. See [docs/TEST_PLAN.md](docs/TEST_PLAN.md).

## API Endpoint

### `GET /api/v1/mcp/pool_status`

Query parameters:
- `address` (string, required) — Pool contract address
- `network` (string, required) — Network identifier (e.g., `eth`, `solana`, `base`)

**Example:**
```bash
curl "http://localhost:3000/api/v1/mcp/pool_status?address=0x88e6a0c2ddd26feeb64f039a2c41296fcb3f5640&network=eth"
```

A fresh body still includes `status`, `health_score`, `recommendation`, and `flags`. It also includes `freshness`, `observed_at`, `expires_at`, `server_time`, and `network`. Stale and unavailable examples are in [docs/FRESHNESS.md](docs/FRESHNESS.md). Missing parameters return 400. An unknown pool returns 404. A known pool with no observation returns 200 and `freshness: "unavailable"`.

Tests and the local benchmark are in [docs/TEST_PLAN.md](docs/TEST_PLAN.md) and [docs/BENCHMARKS.md](docs/BENCHMARKS.md).

## Rug and liquidity alerts

Every new reading of a pool is compared with that pool's own last hour. Four rules raise an alert:

| Rule | Warning | Critical |
|---|---|---|
| Liquidity falls from its 60-minute peak | 25% | 50% |
| Price falls from its 60-minute high, or rises from its low | 20% | 40% |
| A pool that was trading has no trades for 30 minutes | ✓ | |
| The health score drops into a worse band | to WARNING | to DANGER |

All the thresholds are in one file, `config/alert_rules.yml`. The rules are a pure function of the pool's stored readings (`pool_scans`, which now also keeps price and trade counts), so each one is unit tested on its own. Alerts run in the same transaction that records the reading, and only for the newest reading. A late or replayed observation never alerts. A 30-minute cooldown per rule and pool stops repeats, unless the new event is more severe.

Alerts stream live to the dashboard, to `/alerts`, and to each pool's page at `/pools/:network/:address`. The pool page shows that pool's history as three small charts: health score, liquidity, and price. Anyone can subscribe to a pool's alerts without an account:

- **Webhook:** a JSON POST signed with HMAC-SHA256. URLs must be public https addresses, which guards against requests to internal services (SSRF).
- **Telegram:** optional. It is greyed out until `TELEGRAM_BOT_TOKEN` is set.

Delivery runs on the existing Solid Queue worker, with retries. See **[docs/ALERTS.md](docs/ALERTS.md)** for the payload, how to verify signatures, Telegram setup, and the API.

## Health Score Algorithm

| Check | Condition | Penalty | Flag |
|-------|-----------|---------|------|
| Liquidity Depth | `reserve_in_usd < $10,000` | -50 | `critical_low_liquidity` |
| Wash Trading | `volume > reserve × 10` | -30 | `wash_trading_suspected` |
| Pool Age | `age < 1 hour` | -10 | `unseasoned_pool` |

**Status Assignment:**
- `80-100` → **SAFE** → `TRADE_WITH_CAUTION`
- `50-79` → **WARNING** → `MONITOR_CLOSELY`
- `< 50` → **DANGER** → `DO_NOT_TRADE`

## Deployment

### Now: one AWS Lightsail instance

Production runs on a single Lightsail instance on the $12 plan (2 GB RAM, 2 vCPU), with Cloudflare in front for DNS and HTTPS. It is in Singapore (`ap-southeast-1`) for now; the OpenTofu region is a variable, so a later build can go to Malaysia (`ap-southeast-5`). Docker compose runs the whole stack on that box: Caddy, Rails (Puma), Solid Queue, the Python ingestion worker, Postgres 16 and Redis.

| Path | Purpose |
|------|---------|
| `deploy/lightsail/tofu/` | OpenTofu: instance, static IP, firewall (22, 80, 443); adopts the existing server via `imports.tf` |
| `deploy/lightsail/first-boot.sh` | First boot: swap, Docker, clone, systemd unit |
| `deploy/lightsail/compose.yaml` | Production stack with memory limits, volumes and restart policies |

See **[DEPLOY.md](DEPLOY.md)** for the steps, where each secret goes, the Cloudflare DNS record, and the memory budget.

### If it scales: AWS ECS Fargate

The Dockerfiles are also built to run as separate Fargate tasks:

1. **Rails Task:** `Dockerfile` (multi-stage, ~120MB)
2. **Python Worker Task:** `worker/Dockerfile` (~80MB)

In that design both run as separate Fargate tasks within the same ECS cluster, sharing a Redis ElastiCache instance and RDS PostgreSQL database. Move there when one instance is no longer enough: when the web tier needs more than one machine, or Postgres needs managed backups and failover.

## Environment Variables

See `.env.example` for the complete list of required environment variables.

## License

MIT
