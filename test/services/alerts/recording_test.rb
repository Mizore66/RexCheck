# frozen_string_literal: true

require "test_helper"

# Alerts raised through the real write path: ObservationRecorder.record!.
class AlertsRecordingTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  T = Time.utc(2026, 6, 1, 12, 0, 0)

  setup do
    @pool = create_pool!(network: "eth", address: "0xrug")
  end

  def observe(minutes, reserve:, price: 1.0, score: 90, trades: {})
    travel_to(T + minutes.minutes) do
      record_observation!(@pool, observed_at: T + minutes.minutes, score: score, reserve: reserve,
                                 attributes: gecko_attributes(price: price, reserve: reserve, trades: trades))
    end
  end

  test "readings are stored with each scan" do
    result = observe(0, reserve: 80_000, price: 0.0042, trades: { m5: 4, h1: 30 })
    scan = result.scan.reload
    assert_equal BigDecimal("0.0042"), scan.price_usd
    assert_equal 30, scan.trades_h1
    assert_equal T, scan.last_trade_at
  end

  test "a liquidity pull raises one critical alert, broadcast and dispatched" do
    observe(0, reserve: 100_000)
    assert_enqueued_with(job: AlertDispatchJob) do
      observe(2, reserve: 30_000)
    end
    alert = @pool.pool_alerts.sole
    assert_equal [ "liquidity_drop", "critical" ], [ alert.kind, alert.severity ]
    assert_equal T + 2.minutes, alert.observed_at
    assert_equal @pool.reload.latest_scan_id, alert.pool_scan_id
  end

  test "the same rule cools down, but a more severe event still gets through" do
    observe(0, reserve: 100_000)
    observe(2, reserve: 70_000)  # warning
    observe(4, reserve: 65_000)  # still a warning: cooling down
    observe(6, reserve: 30_000)  # now critical: escalates
    assert_equal %w[warning critical], @pool.pool_alerts.order(:observed_at).where(kind: "liquidity_drop").pluck(:severity)

    observe(40, reserve: 10_000) # critical again, outside the 30 minute cooldown
    assert_equal 3, @pool.pool_alerts.where(kind: "liquidity_drop").count
  end

  test "a replayed observation does not raise a second alert" do
    observe(0, reserve: 100_000)
    observe(2, reserve: 30_000)
    observe(2, reserve: 30_000)
    assert_equal 1, @pool.pool_alerts.count
  end

  test "a late observation never raises an alert" do
    observe(0, reserve: 100_000)
    observe(10, reserve: 100_000)
    observe(5, reserve: 10_000)
    assert_equal 0, @pool.pool_alerts.count
  end

  test "writes without provider attributes still work and raise score alerts only" do
    record_observation!(@pool, observed_at: T, score: 90)
    record_observation!(@pool, observed_at: T + 1.minute, score: 30)
    assert_equal [ "health_downgrade" ], @pool.pool_alerts.pluck(:kind)
    assert_nil @pool.pool_scans.order(:observed_at).last.price_usd
  end
end
