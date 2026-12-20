# frozen_string_literal: true

require "test_helper"

class AlertDeliveryTest < ActiveJob::TestCase
  T = Time.utc(2026, 6, 1, 12, 0, 0)

  setup do
    @pool = create_pool!(network: "base", address: "0xdeliver", pool_name: "DLV / WETH")
    @webhook = @pool.alert_subscriptions.create!(channel: "webhook", target: "https://93.184.215.14/hook")
    @critical_only = @pool.alert_subscriptions.create!(channel: "webhook", target: "https://93.184.215.14/crit", min_severity: "critical")
    @other_pool = create_pool!(network: "base", address: "0xother")
    @other_pool.alert_subscriptions.create!(channel: "webhook", target: "https://93.184.215.14/other")
    @calls = []
    AlertDeliveryJob.webhook_notifier = Struct.new(:calls, :code) do
      def deliver(alert, subscription)
        calls << [ alert.id, subscription.id ]
        Alerts::WebhookNotifier::Outcome.new(ok: code == 200, code: code, error: code == 200 ? nil : "http_#{code}")
      end
    end.new(@calls, 200)
  end

  teardown do
    AlertDeliveryJob.webhook_notifier = nil
    AlertDeliveryJob.telegram_client = nil
  end

  def alert!(severity: "warning")
    @pool.pool_alerts.create!(kind: "liquidity_drop", severity: severity, title: "Liquidity falling", detail: "d", observed_at: T)
  end

  test "dispatch sends to the pool's subscribers that want that severity, once" do
    alert = alert!(severity: "warning")
    perform_enqueued_jobs { AlertDispatchJob.perform_now(alert.id) }
    perform_enqueued_jobs { AlertDispatchJob.perform_now(alert.id) }

    assert_equal [ [ alert.id, @webhook.id ] ], @calls
    delivery = AlertDelivery.sole
    assert_equal "delivered", delivery.status
    assert_equal 1, delivery.attempts
    assert @webhook.reload.last_delivered_at
  end

  test "critical alerts reach critical-only subscribers too" do
    alert = alert!(severity: "critical")
    perform_enqueued_jobs { AlertDispatchJob.perform_now(alert.id) }
    assert_equal [ @webhook.id, @critical_only.id ].sort, @calls.map(&:last).sort
  end

  test "a failing endpoint is retried, then marked failed and counted" do
    AlertDeliveryJob.webhook_notifier.code = 500
    alert = alert!
    delivery = AlertDelivery.create!(pool_alert: alert, alert_subscription: @webhook)

    perform_enqueued_jobs { AlertDeliveryJob.perform_later(delivery.id) }

    assert_equal AlertDeliveryJob::ATTEMPTS, @calls.size
    delivery.reload
    assert_equal "failed", delivery.status
    assert_equal 1, @webhook.reload.consecutive_failures
    assert_equal "http_500", @webhook.last_error
  end

  test "a subscription is switched off after too many failures in a row" do
    @webhook.update!(consecutive_failures: AlertSubscription::MAX_CONSECUTIVE_FAILURES - 1)
    @webhook.record_failure!("http_500")
    assert_equal "disabled", @webhook.reload.status
    assert_empty AlertSubscription.wanting(alert!).select { |sub| sub.id == @webhook.id }
  end

  test "telegram without a bot token is skipped, not failed" do
    ENV.delete("TELEGRAM_BOT_TOKEN")
    telegram = @pool.alert_subscriptions.create!(channel: "telegram", target: "12345", status: "active")
    delivery = AlertDelivery.create!(pool_alert: alert!, alert_subscription: telegram)

    AlertDeliveryJob.perform_now(delivery.id)

    assert_equal [ "skipped", "telegram_not_configured" ], [ delivery.reload.status, delivery.error ]
    assert_equal 0, telegram.reload.consecutive_failures
  end

  test "telegram delivery sends an escaped message to the linked chat" do
    sent = []
    AlertDeliveryJob.telegram_client = Alerts::TelegramClient.new(token: "test-token", transport: ->(method, params) { sent << [ method, params ]; 200 })
    @pool.update!(pool_name: "<b>EVIL</b> / USDC")
    telegram = @pool.alert_subscriptions.create!(channel: "telegram", target: "12345", status: "active")
    delivery = AlertDelivery.create!(pool_alert: alert!(severity: "critical"), alert_subscription: telegram)

    AlertDeliveryJob.perform_now(delivery.id)

    assert_equal "delivered", delivery.reload.status
    method, params = sent.sole
    assert_equal "sendMessage", method
    assert_equal "12345", params[:chat_id]
    assert_includes params[:text], "&lt;b&gt;EVIL&lt;/b&gt;"
    assert_includes params[:text], "Liquidity falling"
  end
end
