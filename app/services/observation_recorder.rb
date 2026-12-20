# frozen_string_literal: true

# Writes one valid observation and moves the latest-scan pointer only when this
# observation is newest by observation time. Replays of the same observation
# time do not create another row. A failed caller transaction rolls the write back.
#
# When the provider attributes are passed, the scan also keeps price and trade
# activity (ObservationReadings), and a scan that becomes the pool's newest
# observation is checked by the alert rules (Alerts::Recorder) under the same
# lock. Late and replayed observations never raise alerts.
class ObservationRecorder
  Result = Struct.new(:status, :scan, keyword_init: true)

  def self.record!(pool:, volume_usd:, reserve_in_usd:, health_score:, flags:, observed_at:, observation_clock:, processed_at: Time.current, attributes: nil, poll_interval_seconds: nil, poll_tier: nil)
    unless PoolAssessment.acceptable_score?(health_score)
      AssessmentLog.emit(
        "observation_rejected",
        reason: "invalid_score",
        network_id: pool.network_id,
        pool_address: pool.pool_address
      )
      return Result.new(status: :rejected, scan: nil)
    end

    observed_at = observed_at.utc.change(usec: 0)
    result = nil

    pool.with_lock do
      existing = pool.pool_scans.find_by(observed_at: observed_at)
      if existing
        AssessmentLog.emit(
          "observation_replayed",
          network_id: pool.network_id,
          pool_address: pool.pool_address,
          observed_at: PoolAssessment.iso(observed_at)
        )
        result = Result.new(status: :replay, scan: existing)
        next
      end

      before = PoolAssessment.for_pool(pool, at: processed_at)
      readings = if attributes
        ObservationReadings.from_attributes(attributes, observed_at: observed_at, previous_scan: pool.latest_scan)
      else
        {}
      end
      scan = pool.pool_scans.create!(
        volume_usd: volume_usd,
        reserve_in_usd: reserve_in_usd,
        health_score: health_score.round,
        flags: Array(flags),
        poll_interval_seconds: poll_interval_seconds,
        poll_tier: poll_tier,
        scanned_at: processed_at,
        observed_at: observed_at,
        observation_clock: observation_clock,
        **readings
      )
      promoted = scan.pointer_promoted
      pool.reload

      if promoted
        pool.update!(last_refresh_error: nil, last_refresh_failed_at: nil)
        lag = processed_at - observed_at
        AssessmentLog.emit(
          "observation_recorded",
          network_id: pool.network_id,
          pool_address: pool.pool_address,
          observed_at: PoolAssessment.iso(observed_at),
          processed_at: PoolAssessment.iso(processed_at),
          queue_lag_seconds: lag.round(3),
          observation_clock: observation_clock
        )
        after = PoolAssessment.for_scan(pool, scan, at: processed_at)
        if !before.fresh? && after.fresh?
          AssessmentLog.emit(
            "observation_recovered",
            network_id: pool.network_id,
            pool_address: pool.pool_address,
            observed_at: PoolAssessment.iso(observed_at)
          )
        end
        Alerts::Recorder.call(pool: pool, scan: scan)
        result = Result.new(status: :created, scan: scan)
      else
        AssessmentLog.emit(
          "late_observation_ignored",
          network_id: pool.network_id,
          pool_address: pool.pool_address,
          observed_at: PoolAssessment.iso(observed_at),
          latest_scan_id: pool.latest_scan_id
        )
        result = Result.new(status: :ignored_late, scan: scan)
      end
    end

    result
  end
end
