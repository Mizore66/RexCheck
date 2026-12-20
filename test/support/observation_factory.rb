# frozen_string_literal: true

module ObservationFactory
  def create_pool!(network: "eth", address: "0xpool", **attrs)
    Pool.create!({
      network_id: network,
      pool_address: address,
      pool_name: attrs.delete(:pool_name) || "Test Pool"
    }.merge(attrs))
  end

  def record_observation!(pool, observed_at:, score: 90, volume: 1_000, reserve: 50_000, flags: [], clock: "worker_fetch", processed_at: nil, attributes: nil)
    ObservationRecorder.record!(
      pool: pool,
      volume_usd: volume,
      reserve_in_usd: reserve,
      health_score: score,
      flags: flags,
      observed_at: observed_at,
      observation_clock: clock,
      processed_at: processed_at || observed_at,
      attributes: attributes
    )
  end

  # The parts of a GeckoTerminal pool payload that ObservationReadings reads.
  # trades: counts per window, split evenly between buys and sells.
  def gecko_attributes(price: 1.0, reserve: 50_000, trades: {})
    windows = { m5: 2, m15: 6, m30: 12, h1: 24, h6: 140, h24: 576 }.merge(trades)
    {
      "base_token_price_usd" => price.to_s,
      "reserve_in_usd" => reserve.to_s,
      "transactions" => windows.transform_keys(&:to_s).transform_values { |n| { "buys" => n / 2, "sells" => n - n / 2 } }
    }
  end
end
