# frozen_string_literal: true

require "test_helper"

class AlertsWebhookTest < ActiveSupport::TestCase
  T = Time.utc(2026, 6, 1, 12, 0, 0)

  test "only public https URLs are accepted" do
    policy = Alerts::WebhookUrlPolicy
    assert_nil policy.check("https://93.184.215.14/hook")
    assert_equal "must be a full URL", policy.check("not a url")
    assert_equal "must be a full URL", policy.check("ftp://example.com/x")
    assert_equal "must not contain a username or password", policy.check("https://user:pw@93.184.215.14/")
    %w[127.0.0.1 10.1.2.3 192.168.1.10 172.20.0.5 169.254.169.254 [::1] 0.0.0.0].each do |host|
      assert_equal "must be a public address", policy.check("https://#{host}/hook"), host
    end
  end

  test "http is refused in production" do
    assert_equal "must use https", Alerts::WebhookUrlPolicy.check("http://93.184.215.14/hook", production: true)
    assert_nil Alerts::WebhookUrlPolicy.check("http://93.184.215.14/hook", production: false)
  end

  test "localhost receivers are allowed only when asked for outside production" do
    ENV["REXCHECK_WEBHOOK_ALLOW_PRIVATE"] = "1"
    assert_nil Alerts::WebhookUrlPolicy.check("http://127.0.0.1:9000/hook")
    assert_equal "must use https", Alerts::WebhookUrlPolicy.check("http://127.0.0.1:9000/hook", production: true)
    assert_equal "must be a public address", Alerts::WebhookUrlPolicy.check("https://127.0.0.1:9000/hook", production: true)
  ensure
    ENV.delete("REXCHECK_WEBHOOK_ALLOW_PRIVATE")
  end

  test "the body is signed with the subscription secret and a timestamp" do
    pool = create_pool!(network: "eth", address: "0xsig", pool_name: "SIG / USDC")
    subscription = pool.alert_subscriptions.create!(channel: "webhook", target: "https://93.184.215.14/hook")
    alert = PoolAlert.new(pool: pool, kind: "price_move", severity: "critical", title: "Price crashing",
                          detail: "Price fell 50%.", metrics: { move_pct: 50.0 }, observed_at: T)
    sent = nil
    notifier = Alerts::WebhookNotifier.new(
      transport: ->(url, body, headers) { sent = [ url, body, headers ]; 204 },
      clock: -> { T }
    )

    outcome = notifier.deliver(alert, subscription)

    assert outcome.ok
    url, body, headers = sent
    assert_equal subscription.target, url
    assert_equal T.to_i.to_s, headers["X-RexCheck-Timestamp"]
    expected = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", subscription.signing_secret, "#{T.to_i}.#{body}")
    assert_equal expected, headers["X-RexCheck-Signature"]
    json = JSON.parse(body)
    assert_equal "pool_alert", json["event"]
    assert_equal "Price crashing", json.dig("alert", "title")
    assert_equal "0xsig", json.dig("alert", "pool", "address")
    assert_includes json["manage_url"], subscription.token
  end

  test "non-2xx and network errors are failures with a reason" do
    pool = create_pool!(network: "eth", address: "0xfail")
    subscription = pool.alert_subscriptions.create!(channel: "webhook", target: "https://93.184.215.14/hook")
    alert = PoolAlert.new(pool: pool, kind: "went_quiet", severity: "warning", title: "t", detail: "d", observed_at: T)

    outcome = Alerts::WebhookNotifier.new(transport: ->(*) { 500 }).deliver(alert, subscription)
    assert_equal [ false, 500, "http_500" ], [ outcome.ok, outcome.code, outcome.error ]

    outcome = Alerts::WebhookNotifier.new(transport: ->(*) { raise Net::OpenTimeout }).deliver(alert, subscription)
    assert_equal [ false, "timeout" ], [ outcome.ok, outcome.error ]
  end
end
