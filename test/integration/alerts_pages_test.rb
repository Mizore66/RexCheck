# frozen_string_literal: true

require "test_helper"

class AlertsPagesTest < ActionDispatch::IntegrationTest
  T = Time.utc(2026, 6, 1, 12, 0, 0)

  setup do
    @pool = create_pool!(network: "eth", address: "0xAbCpage", pool_name: "PAGE / WETH")
    travel_to(T) do
      record_observation!(@pool, observed_at: T - 4.minutes, reserve: 100_000, attributes: gecko_attributes(price: 2.0, reserve: 100_000))
      record_observation!(@pool, observed_at: T - 1.minute, reserve: 30_000, attributes: gecko_attributes(price: 0.9, reserve: 30_000))
    end
  end

  teardown do
    %w[TELEGRAM_BOT_TOKEN TELEGRAM_BOT_USERNAME TELEGRAM_WEBHOOK_SECRET].each { |key| ENV.delete(key) }
  end

  test "the dashboard shows the live alert feed and links pools to their page" do
    travel_to(T) { get board_path }
    assert_response :success
    assert_select "[data-testid='dashboard-alerts'] [data-testid='alert-item'][data-alert-kind='liquidity_drop']", 1
    assert_select "a.pool-link[href='/pools/eth/0xAbCpage']"
  end

  test "the alerts page lists alerts and filters by severity" do
    travel_to(T) { get alerts_path }
    assert_response :success
    assert_select "[data-testid='alert-item']", 2
    travel_to(T) { get alerts_path(severity: "warning") }
    assert_select "[data-testid='alert-item']", 0
    assert_select "[data-testid='alert-item'][data-severity='warning']", 0
  end

  test "the pool page shows readings, history, its alerts and the subscribe form" do
    travel_to(T) { get pool_path(network: "eth", address: "0xAbCpage") }
    assert_response :success
    assert_select "#pool-title", "PAGE / WETH"
    assert_select "[data-testid='pool-history'][data-points='2']"
    assert_select "[data-testid='history-table'] tbody tr", 2
    assert_select "#pool_alerts [data-testid='alert-item']", 2
    assert_select "[data-testid='last-trade']", "Within 5 minutes"
    assert_select "input[type=radio][value='telegram'][disabled]"
  end

  test "an unknown pool is a 404, and identity is network plus case-sensitive address" do
    get pool_path(network: "eth", address: "0xabcpage")
    assert_response :not_found
    get pool_path(network: "base", address: "0xAbCpage")
    assert_response :not_found
  end

  test "subscribing by webhook leads to the private manage page" do
    subscribe(channel: "webhook", url: "https://93.184.215.14/hook", min_severity: "critical")
    subscription = AlertSubscription.sole
    assert_redirected_to alert_subscription_path(subscription.token)
    assert_equal [ "active", "critical" ], [ subscription.status, subscription.min_severity ]

    follow_redirect!
    assert_select "[data-testid='subscription-status']", /Active/
    assert_select "[data-testid='signing-secret']", subscription.signing_secret

    path = alert_subscription_path(subscription.token)
    delete path, params: { authenticity_token: form_token("form[action='#{path}']") }
    assert_redirected_to "/pools/eth/0xAbCpage"
    assert_equal 0, AlertSubscription.count
  end

  test "a bad webhook URL goes back to the form with the reason" do
    subscribe(channel: "webhook", url: "http://169.254.169.254/latest")
    assert_redirected_to "/pools/eth/0xAbCpage#subscribe"
    assert_match "Webhook URL must be a public address", flash[:alert]
    assert_equal 0, AlertSubscription.count
  end

  test "telegram is refused until the bot is configured" do
    subscribe(channel: "telegram")
    assert_match "not set up", flash[:alert]
    assert_equal 0, AlertSubscription.count
  end

  test "telegram subscribe starts pending and the bot's /start links the chat" do
    ENV["TELEGRAM_BOT_TOKEN"] = "test-token"
    ENV["TELEGRAM_BOT_USERNAME"] = "RexCheckBot"
    ENV["TELEGRAM_WEBHOOK_SECRET"] = "s3cret"

    subscribe(channel: "telegram")
    subscription = AlertSubscription.sole
    assert subscription.pending?
    follow_redirect!
    assert_select "[data-testid='telegram-link'][href='https://t.me/RexCheckBot?start=#{subscription.token}']"

    update = { message: { text: "/start #{subscription.token}", chat: { id: 4242 } } }
    post telegram_webhook_path, params: update, as: :json
    assert_response :unauthorized
    assert subscription.reload.pending?

    with_telegram_transport do
      post telegram_webhook_path, params: update, as: :json, headers: { "X-Telegram-Bot-Api-Secret-Token" => "s3cret" }
    end
    assert_response :ok
    assert_equal [ "active", "4242" ], [ subscription.reload.status, subscription.target ]
  end

  test "the telegram webhook is not there without a bot" do
    post telegram_webhook_path, params: { message: { text: "/start x" } }, as: :json
    assert_response :not_found
  end

  test "JSON API: alerts, history, subscribe and unsubscribe" do
    travel_to(T) { get "/api/v1/alerts", params: { network: "eth", address: "0xAbCpage" } }
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal %w[liquidity_drop price_move].sort, body["alerts"].map { |a| a["kind"] }.sort
    assert_equal "no-store", response.headers["Cache-Control"]

    travel_to(T) { get "/api/v1/pool_history", params: { network: "eth", address: "0xAbCpage" } }
    history = JSON.parse(response.body)
    assert_equal [ 100_000.0, 30_000.0 ], history["points"].map { |p| p["liquidity"] }
    assert_equal 2, history["alerts"].size

    get "/api/v1/pool_history", params: { network: "eth" }
    assert_response :bad_request

    post "/api/v1/alert_subscriptions", params: { network: "eth", address: "0xAbCpage", channel: "webhook", url: "https://93.184.215.14/hook" }, as: :json
    assert_response :created
    created = JSON.parse(response.body)
    assert_equal "active", created["status"]
    assert created["signing_secret"].present?
    assert_includes created["manage_url"], created["token"]

    post "/api/v1/alert_subscriptions", params: { network: "eth", address: "0xAbCpage", channel: "webhook", url: "https://10.0.0.1/x" }, as: :json
    assert_response :unprocessable_entity

    delete "/api/v1/alert_subscriptions/#{created['token']}"
    assert_response :no_content
    assert_equal 0, AlertSubscription.count
  end

  test "the existing pool_status API keeps every field" do
    travel_to(T) { get "/api/v1/mcp/pool_status", params: { network: "eth", address: "0xAbCpage" } }
    body = JSON.parse(response.body)
    # Alerts add nothing here. Other features may add fields; none may go.
    existing = %w[pool_address network freshness observed_at expires_at server_time observation_clock status health_score recommendation flags degraded_refresh degraded_refresh_reason historical]
    assert_empty existing - body.keys
    assert_equal "fresh", body["freshness"]
  end

  private

  # Loads the pool page and posts its form with the real CSRF token.
  def subscribe(**fields)
    travel_to(T) { get pool_path(network: "eth", address: "0xAbCpage") }
    post alert_subscriptions_path(network: "eth", address: "0xAbCpage"),
         params: { authenticity_token: form_token, alert_subscription: fields }
  end

  def form_token(form = "form")
    css_select("#{form} input[name='authenticity_token']").first["value"]
  end

  def with_telegram_transport
    original = Alerts::TelegramClient.instance_method(:call)
    Alerts::TelegramClient.define_method(:call) { |*| 200 }
    yield
  ensure
    Alerts::TelegramClient.define_method(:call, original)
  end
end
