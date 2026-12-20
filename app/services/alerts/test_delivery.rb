# frozen_string_literal: true

module Alerts
  # A sample alert sent at once from the manage page. It is built in memory
  # and never saved, so it does not appear in the feed or the history.
  module TestDelivery
    module_function

    def call(subscription, webhook_notifier: WebhookNotifier.new, telegram_client: TelegramClient.new)
      return WebhookNotifier::Outcome.new(ok: false, error: "waiting for Telegram Start") unless subscription.active?

      alert = PoolAlert.new(
        pool: subscription.pool,
        kind: "liquidity_drop",
        severity: "warning",
        title: "Test alert",
        detail: "This is a test from RexCheck. Real alerts for this pool will look like this.",
        metrics: { test: true },
        observed_at: Time.current
      )
      if subscription.webhook?
        webhook_notifier.deliver(alert, subscription)
      else
        telegram_client.send_message(subscription.target, TelegramClient.alert_text(alert))
      end
    end
  end
end
