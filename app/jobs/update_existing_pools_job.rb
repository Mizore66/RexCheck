class UpdateExistingPoolsJob < ApplicationJob
  queue_as :default

  # The fallback refresh, used only while the worker's polling scheduler is
  # not running (see PollSchedule). While it runs, this job only hands the
  # scheduler the pools Rails knows, so the two never spend the same
  # GeckoTerminal rate limit twice.
  #
  # Fallback: five slots always revisit the newest pools. The other five
  # rotate older pools. Pools beyond that capacity age out of the freshness
  # TTL instead of the TTL growing.
  BATCH_SIZE = 10
  MAX_ATTEMPTS = 2

  class_attribute :client, instance_accessor: false

  def perform
    if PollSchedule.running?
      tracked = PollSchedule.track!(Pool.select(:network_id, :pool_address))
      AssessmentLog.emit("refresh_delegated", tracked_pools: tracked)
      return
    end

    latest_pools = Pool.order(created_at: :desc).limit(5).to_a
    remaining = BATCH_SIZE - latest_pools.size
    oldest_pools = if remaining.positive?
      Pool.left_outer_joins(:latest_scan)
          .where.not(id: latest_pools.map(&:id))
          .order(Arel.sql("pool_scans.observed_at ASC NULLS FIRST, pool_scans.scanned_at ASC NULLS FIRST"))
          .limit(remaining)
          .to_a
    else
      []
    end

    (latest_pools + oldest_pools).each do |pool|
      fetch_and_update_pool(pool)
      delay = ENV.fetch("REXCHECK_REFRESH_DELAY_SECONDS", "1").to_f
      sleep(delay) if delay.positive?
    end
  end

  private

  def fetch_and_update_pool(pool)
    attempt = 0
    result = nil
    loop do
      attempt += 1
      result = fetch_client.fetch_pool(network: pool.network_id, address: pool.pool_address)
      break unless result.error == "http_429" && attempt < MAX_ATTEMPTS

      sleep(result.retry_after.to_i)
    end

    unless result.ok
      mark_failure(pool, result.error || "refresh_failed")
      return
    end

    validation = ObservationValidator.validate(
      result.attributes,
      observed_at: result.observed_at,
      observation_clock: "rails_fetch",
      at: Time.current
    )
    unless validation.ok
      mark_failure(pool, validation.error)
      return
    end

    scored = score_attributes(result.attributes)
    unless scored
      mark_failure(pool, "scoring_failure")
      return
    end

    TokenSymbolExtractor.assign!(pool, {
      base_token_symbol: result.base_token_symbol,
      quote_token_symbol: result.quote_token_symbol
    })

    outcome = ObservationRecorder.record!(
      pool: pool,
      volume_usd: validation.volume_usd,
      reserve_in_usd: validation.reserve_in_usd,
      health_score: scored.health_score,
      flags: scored.flags,
      observed_at: validation.observed_at,
      observation_clock: "rails_fetch",
      processed_at: Time.current,
      attributes: result.attributes
    )
    if outcome.status == :replay
      pool.update!(last_refresh_error: nil, last_refresh_failed_at: nil)
    end
  rescue StandardError => e
    mark_failure(pool, "refresh_failed")
    AssessmentLog.emit("refresh_failed", reason: e.class.name, network_id: pool.network_id, pool_address: pool.pool_address)
  end

  def fetch_client
    self.class.client || GeckoTerminalClient.new
  end

  def score_attributes(attrs)
    result = RiskCalculator.new(attributes: attrs).call
    return nil unless PoolAssessment.acceptable_score?(result.health_score)

    result
  rescue StandardError
    nil
  end

  def mark_failure(pool, error)
    pool.update!(last_refresh_error: error, last_refresh_failed_at: Time.current)
    AssessmentLog.emit(
      "refresh_failed",
      reason: error,
      network_id: pool.network_id,
      pool_address: pool.pool_address,
      observed_at: PoolAssessment.iso(pool.latest_scan&.observed_at)
    )
  end
end
