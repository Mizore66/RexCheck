# frozen_string_literal: true

# A pool's recent observations and alerts, for the history chart on the pool
# page and for GET /api/v1/pool_history.
#
# The window is the last 24 hours. A quiet pool with fewer than two readings
# in that time falls back to its last MIN_POINTS readings, so the chart always
# has a line to draw when there is any history at all.
class PoolHistory
  WINDOW = 24.hours
  MAX_POINTS = 400
  MIN_POINTS = 30

  attr_reader :pool, :at

  def initialize(pool, at: Time.current)
    @pool = pool
    @at = at
  end

  def scans
    @scans ||= begin
      recent = base.where(observed_at: (at - WINDOW)..at).order(observed_at: :desc).limit(MAX_POINTS).to_a
      recent = base.where(observed_at: ..at).order(observed_at: :desc).limit(MIN_POINTS).to_a if recent.size < 2
      recent.reverse
    end
  end

  def alerts
    @alerts ||= begin
      since = scans.first&.observed_at || (at - WINDOW)
      pool.pool_alerts.where(observed_at: since..at).recent.limit(100).to_a
    end
  end

  def points
    scans.map do |scan|
      {
        t: PoolAssessment.iso(scan.observed_at),
        score: scan.health_score,
        liquidity: scan.reserve_in_usd&.to_f,
        price: scan.price_usd&.to_f,
        volume: scan.volume_usd&.to_f,
        trades_h1: scan.trades_h1,
        last_trade_at: PoolAssessment.iso(scan.last_trade_at)
      }
    end
  end

  def as_json(*)
    {
      network: pool.network_id,
      pool_address: pool.pool_address,
      server_time: PoolAssessment.iso(at),
      points: points,
      alerts: alerts.map { |alert| alert.as_json.except(:pool) }
    }
  end

  private

  def base
    pool.pool_scans.where.not(observed_at: nil)
  end
end
