# frozen_string_literal: true

module ObservationFactory
  def create_pool!(network: "eth", address: "0xpool", **attrs)
    Pool.create!({
      network_id: network,
      pool_address: address,
      pool_name: attrs.delete(:pool_name) || "Test Pool"
    }.merge(attrs))
  end

  def record_observation!(pool, observed_at:, score: 90, volume: 1_000, reserve: 50_000, flags: [], clock: "worker_fetch", processed_at: nil)
    ObservationRecorder.record!(
      pool: pool,
      volume_usd: volume,
      reserve_in_usd: reserve,
      health_score: score,
      flags: flags,
      observed_at: observed_at,
      observation_clock: clock,
      processed_at: processed_at || observed_at
    )
  end
end
