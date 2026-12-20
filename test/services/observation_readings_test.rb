# frozen_string_literal: true

require "test_helper"

class ObservationReadingsTest < ActiveSupport::TestCase
  T = Time.utc(2026, 6, 1, 12, 0, 0)

  def readings(trades, previous: nil, price: 2.5)
    ObservationReadings.from_attributes(gecko_attributes(price: price, trades: trades), observed_at: T, previous_scan: previous)
  end

  test "keeps price and trade counts as buys plus sells" do
    r = readings({ m5: 3, m30: 10, h1: 21, h24: 400 })
    assert_equal BigDecimal("2.5"), r[:price_usd]
    assert_equal 3, r[:trades_m5]
    assert_equal 10, r[:trades_m30]
    assert_equal 21, r[:trades_h1]
    assert_equal 400, r[:trades_h24]
  end

  test "last trade is the observation time when the 5 minute window had trades" do
    assert_equal T, readings({ m5: 1 })[:last_trade_at]
  end

  test "last trade is bounded by the first window that had a trade" do
    assert_equal T - 5.minutes, readings({ m5: 0, m15: 4 })[:last_trade_at]
    assert_equal T - 30.minutes, readings({ m5: 0, m15: 0, m30: 0, h1: 2 })[:last_trade_at]
    assert_equal T - 6.hours, readings({ m5: 0, m15: 0, m30: 0, h1: 0, h6: 0, h24: 1 })[:last_trade_at]
  end

  test "with no trades in any window the previous estimate is kept" do
    previous = PoolScan.new(last_trade_at: T - 2.days)
    quiet = { m5: 0, m15: 0, m30: 0, h1: 0, h6: 0, h24: 0 }
    assert_equal T - 2.days, readings(quiet, previous: previous)[:last_trade_at]
    assert_nil readings(quiet)[:last_trade_at]
  end

  test "missing or bad values become nil instead of zero" do
    r = ObservationReadings.from_attributes({ "base_token_price_usd" => "n/a" }, observed_at: T)
    assert_nil r[:price_usd]
    assert_nil r[:trades_h1]
    assert_nil r[:last_trade_at]
  end
end
