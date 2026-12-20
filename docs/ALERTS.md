# Rug and liquidity alerts

RexCheck compares each new reading of a pool with that pool's own recent history. When liquidity drops sharply, the price swings, trading stops, or the health score falls into a worse band, it raises an alert. Alerts appear live on the dashboard, on `/alerts`, and on the pool's page, and anyone can subscribe to a pool's alerts by webhook or Telegram.

## How it works

```
GeckoTerminal payload ─▶ ObservationRecorder.record!  (one transaction, pool row locked)
                           ├─ pool_scans row: score, liquidity, volume, price, trade counts
                           └─ Alerts::Recorder ─▶ Alerts::Detector (pure rules)
                                                    └─ pool_alerts rows (after cooldown)
after commit ─▶ Turbo stream: dashboard feed, /alerts, pool page
             └▶ AlertDispatchJob ─▶ one AlertDeliveryJob per subscriber ─▶ webhook / Telegram
```

- **History is `pool_scans`.** Every observation already had a row. It now also keeps `price_usd`, trade counts for the 5-minute, 30-minute, 1-hour and 24-hour windows, and `last_trade_at`.
- **Last trade is an estimate.** GeckoTerminal reports trade counts in rolling windows but no last-trade time. `last_trade_at` is the observation time minus the start of the smallest window that had a trade, so it is precise to that window. With no trades in 24 hours the previous estimate is kept.
- **Only the newest reading is checked.** A late or replayed observation never raises an alert, because it never becomes the pool's current reading.
- **Detection is pure.** `Alerts::Detector` takes a scan and its history and returns candidates. It is unit tested without a database.

## Rules

All thresholds live in [`config/alert_rules.yml`](../config/alert_rules.yml). Edit the file and restart.

| Rule | Fires when | Warning | Critical |
|---|---|---|---|
| `liquidity_drop` | Liquidity fell from its highest point in the last 60 minutes. Pools that peaked under $5,000 are ignored. | 25% | 50% |
| `price_move` | Price fell from its 60-minute high, or rose from its 60-minute low. The larger move is reported. | 20% | 40% |
| `went_quiet` | No trades in the last 30 minutes, when the previous reading had trades and the pool averaged at least 12 trades an hour over 24 hours. Fires once, on the change. | always | — |
| `health_downgrade` | The health score moved into a worse band. | SAFE → WARNING | into DANGER |

**Cooldown:** the same rule on the same pool stays silent for 30 minutes after it fires, unless the new event is more severe.

## Subscribing

There are no accounts. Subscribing from the pool page, or through the API, creates a subscription with a random token. Its manage page, `/alert_subscriptions/<token>`, is the only key to it: from there a subscriber can send a test alert or unsubscribe.

### Webhook

RexCheck POSTs JSON to the subscriber's URL:

```json
{
  "event": "pool_alert",
  "alert": {
    "id": "…", "kind": "liquidity_drop", "severity": "critical",
    "title": "Liquidity pulled",
    "detail": "Liquidity fell 84% from $251,000 to $41,000 in 46 minutes.",
    "metrics": { "drop_pct": 83.7, "from_usd": 251000.0, "to_usd": 41000.0, "window_minutes": 60 },
    "observed_at": "2026-06-01T12:01:30Z",
    "pool": { "network": "base", "address": "0x…", "name": "RUG / WETH" }
  },
  "pool_url": "https://…/pools/base/0x…",
  "manage_url": "https://…/alert_subscriptions/…"
}
```

Each request is signed with the subscription's secret, shown on its manage page:

```
X-RexCheck-Timestamp: 1780315290
X-RexCheck-Signature: sha256=<hex HMAC-SHA256 of "<timestamp>.<raw body>">
```

To verify in Ruby: `OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")`. Reject old timestamps to stop replays.

Safety rules for webhook URLs, in `Alerts::WebhookUrlPolicy`:

- https only in production.
- Every address the host resolves to must be public. Loopback, private ranges, link-local (including `169.254.169.254`), CGNAT and IPv6 local ranges are refused.
- The request connects to the address that was checked, so a second DNS answer cannot point it somewhere private.
- Redirects are not followed, and URLs with credentials are refused.

A failed send is retried with growing waits, five attempts over about five minutes. After 10 failed alerts in a row the subscription is switched off and its manage page says why. The unique `(alert, subscription)` delivery row means a retried job never sends the same alert twice.

### Telegram (optional)

Without `TELEGRAM_BOT_TOKEN`, Telegram is greyed out on the pool page, the API refuses it, `/telegram/webhook` returns 404, and nothing breaks.

To turn it on:

1. Create a bot with [@BotFather](https://t.me/BotFather) and copy its token and username.
2. Set `TELEGRAM_BOT_TOKEN`, `TELEGRAM_BOT_USERNAME`, `TELEGRAM_WEBHOOK_SECRET` (any long random string) and `REXCHECK_PUBLIC_URL`.
3. Run `bundle exec rails telegram:set_webhook` once (on Lightsail: put the values in `deploy/lightsail/.env`, then `docker compose up -d` and `docker compose exec web rails telegram:set_webhook`). Telegram only delivers to HTTPS, so this needs the domain, not the bare IP. It tells Telegram to deliver bot messages to `<REXCHECK_PUBLIC_URL>/telegram/webhook`.

A subscriber chooses Telegram and gets a `t.me/<bot>?start=<token>` link. Pressing **Start** sends `/start <token>` to the bot. Telegram forwards it with the secret header, and RexCheck links that chat to the subscription.

## API

| Request | Returns |
|---|---|
| `GET /api/v1/alerts?network=&address=&severity=&limit=` | Newest alerts, for all pools or one |
| `GET /api/v1/pool_history?network=&address=` | The readings and alerts behind the pool page chart |
| `POST /api/v1/alert_subscriptions` with `network`, `address`, `channel` (`webhook` or `telegram`), `url` or `chat_id`, `min_severity` | `201` with `token`, `signing_secret`, `manage_url`, and `telegram_link` while pending |
| `DELETE /api/v1/alert_subscriptions/:token` | `204` |

Subscription creation is limited to 10 a minute per client.

## Production configuration

| Variable | Needed for |
|---|---|
| `REXCHECK_PUBLIC_URL` | Absolute links in webhook bodies and Telegram messages. Without it, the Lightsail stack's `SITE_ADDRESS` is used (`https://` added when it has no scheme), and outside that `http://localhost:3000`. |
| `TELEGRAM_BOT_TOKEN`, `TELEGRAM_BOT_USERNAME`, `TELEGRAM_WEBHOOK_SECRET` | Telegram only. Optional. |

Delivery runs on the existing Solid Queue worker (`bin/jobs`), and live updates use the existing Action Cable Redis. No new service is needed. Outbound HTTPS from the worker must reach subscribers' webhook hosts and `api.telegram.org`.
