# frozen_string_literal: true

require "test_helper"

# The cadence a person sees: per pool on the dashboard, in the band, in the
# polling panel, and in the API.
class PollingDisplayTest < ActionDispatch::IntegrationTest
  OBSERVED = Time.utc(2026, 6, 1, 12, 0, 0)

  setup do
    @previous_ttl = ENV["REXCHECK_FRESHNESS_TTL_SECONDS"]
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "180"
    @busy = create_pool!(network: "eth", address: "0xbusy", pool_name: "BUSY / WETH")
    @quiet = create_pool!(network: "eth", address: "0xquiet", pool_name: "QUIET / WETH")
    @rotated = create_pool!(network: "eth", address: "0xrotated", pool_name: "ROTATED / WETH")
    record(@busy, 60, "busy")
    record(@quiet, 1800, "dormant")
    record_observation!(@rotated, observed_at: OBSERVED)
  end

  teardown do
    @previous_ttl ? ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = @previous_ttl : ENV.delete("REXCHECK_FRESHNESS_TTL_SECONDS")
  end

  def record(pool, interval, tier)
    ObservationRecorder.record!(
      pool: pool, volume_usd: 1_000, reserve_in_usd: 90_000, health_score: 90, flags: [],
      observed_at: OBSERVED, observation_clock: "worker_fetch", processed_at: OBSERVED,
      poll_interval_seconds: interval, poll_tier: tier
    )
  end

  def row(body, name)
    body[/<tr id="pool-live-[^"]*".*?#{Regexp.escape(name)}.*?<\/tr>/m]
  end

  test "each pool row says how often that pool is checked" do
    publish_scheduler_status
    travel_to(OBSERVED + 30) { get board_path }
    assert_response :success

    assert_includes row(response.body, "BUSY / WETH"), "Checked every 1 min · Busy"
    assert_includes row(response.body, "QUIET / WETH"), "Checked every 30 min · Dormant"
    assert_includes row(response.body, "ROTATED / WETH"), "Checked in rotation"
    assert_includes response.body, "stays current for 32 min"
  end

  test "the band and panel explain the cadence and the budget while the scheduler runs" do
    publish_scheduler_status(calls: 4, budget: 5, demand: 3.2)
    travel_to(OBSERVED + 30) { get board_path }

    assert_select "[data-testid=band-cadence]", text: /from every 1 min for busy pools to every 30 min for dormant ones/
    assert_select "[data-testid=polling-calls]", text: "4"
    assert_select "turbo-frame#polling", text: /Using 4\s+of 5\s+GeckoTerminal calls a minute/
    assert_select "turbo-frame#polling tr[data-tier=busy] td.num", text: "4"
    assert_select "turbo-frame#polling", text: /needs 3.2 calls a minute/
  end

  test "the panel warns when the scheduler is paused or over budget" do
    publish_scheduler_status(demand: 9.0, paused_until: OBSERVED + 90)
    travel_to(OBSERVED + 30) { get polling_path }
    assert_select "[data-testid=polling-paused]", text: /Paused until 12:01:30 UTC/

    publish_scheduler_status(demand: 9.0)
    travel_to(OBSERVED + 30) { get polling_path }
    assert_select "turbo-frame#polling", text: /needs 9.0 calls a minute, more than the budget/
  end

  test "without the scheduler the dashboard says Rails refreshes in rotation" do
    travel_to(OBSERVED + 30) { get board_path }
    assert_select "[data-testid=polling-fallback]", text: /not running/
    assert_select "[data-testid=band-cadence]", count: 0
    assert_includes response.body, "A reading expires 3 minutes after it is observed."
  end

  test "the scheduler API reports the budget and tiers" do
    get api_v1_scheduler_path
    assert_equal({ "running" => false, "poll_grace_seconds" => 120, "fallback" => "rails_rotation", "ttl_seconds" => 180 }, response.parsed_body)

    publish_scheduler_status(calls: 2)
    get api_v1_scheduler_path
    body = response.parsed_body
    assert body["running"]
    assert_equal 2, body["calls_last_minute"]
    assert_equal({ "name" => "busy", "label" => "Busy", "interval_seconds" => 60, "pools" => 4, "rule" => "rule for busy" }, body["tiers"].first)
    assert_equal "no-store", response.headers["Cache-Control"]
  end

  test "pool status reports the pool's cadence" do
    travel_to(OBSERVED + 20.minutes) { get "/api/v1/mcp/pool_status", params: { network: "eth", address: "0xquiet" } }
    body = response.parsed_body
    assert_equal "fresh", body["freshness"]
    assert_equal 1800, body["poll_interval_seconds"]
    assert_equal "dormant", body["poll_tier"]
    assert_equal 1920, body["ttl_seconds"]
  end
end
