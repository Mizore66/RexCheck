# frozen_string_literal: true

# Shared current-state policy for web, API, aggregates, and broadcasts.
# Historical scan rows stay stored. This object only derives what is current
# at an explicit clock. Nothing here is persisted as a stale flag.
class PoolAssessment
  FRESH = "fresh"
  STALE = "stale"
  UNAVAILABLE = "unavailable"

  # Newest five pools are refreshed about once a minute. The other five slots
  # in each minute rotate the rest. A 180s TTL keeps a healthy priority pool
  # current and lets older pools go stale when the rotation cannot reach them.
  # Do not raise this to hide capacity limits. See docs/FRESHNESS.md.
  DEFAULT_TTL_SECONDS = 180
  CLOCK_SKEW_SECONDS = 5

  attr_reader :pool, :scan, :freshness, :observed_at, :expires_at, :server_time,
              :health_score, :status, :recommendation, :flags,
              :volume_usd, :reserve_in_usd, :historical, :observation_clock,
              :degraded_refresh, :degraded_refresh_reason

  def self.ttl_seconds
    Integer(ENV.fetch("REXCHECK_FRESHNESS_TTL_SECONDS", DEFAULT_TTL_SECONDS))
  end

  def self.clock_skew_seconds
    CLOCK_SKEW_SECONDS
  end

  def self.iso(time)
    return nil if time.nil?

    time.utc.iso8601
  end

  def self.acceptable_score?(score)
    return false unless score.is_a?(Numeric)
    return false unless score.finite?
    return false unless score >= 0 && score <= 100

    rounded = score.round
    rounded >= 0 && rounded <= 100
  end

  def self.band_status(score)
    case score
    when 80..100 then "SAFE"
    when 50..79 then "WARNING"
    when 0..49 then "DANGER"
    end
  end

  def self.recommendation_for(status)
    case status
    when "SAFE" then "TRADE_WITH_CAUTION"
    when "WARNING" then "MONITOR_CLOSELY"
    when "DANGER" then "DO_NOT_TRADE"
    end
  end

  def self.for_pool(pool, at:)
    new(pool: pool, scan: pool&.latest_scan, at: at)
  end

  def self.for_scan(pool, scan, at:)
    new(pool: pool, scan: scan, at: at)
  end

  def self.status_counts(at: Time.current)
    counts = {
      total_pools: 0,
      fresh_count: 0,
      safe_count: 0,
      warning_count: 0,
      danger_count: 0,
      stale_count: 0,
      unavailable_count: 0,
      manifest: []
    }

    Pool.includes(:latest_scan).to_a.each do |pool|
      assessment = for_pool(pool, at: at)
      counts[:total_pools] += 1
      counts[:manifest] << {
        key: pool.identity_key,
        freshness: assessment.freshness,
        expires_at: iso(assessment.expires_at),
        status: assessment.fresh? ? assessment.status : nil
      }

      case assessment.freshness
      when FRESH
        counts[:fresh_count] += 1
        case assessment.status
        when "SAFE" then counts[:safe_count] += 1
        when "WARNING" then counts[:warning_count] += 1
        when "DANGER" then counts[:danger_count] += 1
        end
      when STALE
        counts[:stale_count] += 1
      else
        counts[:unavailable_count] += 1
      end
    end

    counts
  end

  def initialize(pool:, scan:, at:)
    @pool = pool
    @scan = scan
    @server_time = at
    @flags = []
    @health_score = nil
    @status = "UNKNOWN"
    @recommendation = nil
    @observed_at = nil
    @expires_at = nil
    @historical = nil
    @observation_clock = nil
    @volume_usd = nil
    @reserve_in_usd = nil
    @degraded_refresh = false
    @degraded_refresh_reason = nil
    classify
  end

  def fresh?
    freshness == FRESH
  end

  def stale?
    freshness == STALE
  end

  def unavailable?
    freshness == UNAVAILABLE
  end

  def as_json(*)
    {
      pool_address: pool&.pool_address,
      network: pool&.network_id,
      freshness: freshness,
      observed_at: self.class.iso(observed_at),
      expires_at: self.class.iso(expires_at),
      server_time: self.class.iso(server_time),
      observation_clock: observation_clock,
      status: status,
      health_score: health_score,
      recommendation: recommendation,
      flags: flags,
      degraded_refresh: degraded_refresh,
      degraded_refresh_reason: degraded_refresh_reason,
      historical: historical
    }
  end

  private

  def classify
    note_degraded_refresh

    unless valid_observation?(scan)
      @freshness = UNAVAILABLE
      @recommendation = "NO_DATA_AVAILABLE"
      return
    end

    if implausibly_future?(scan.observed_at, server_time)
      @freshness = UNAVAILABLE
      @recommendation = "NO_DATA_AVAILABLE"
      return
    end

    @observed_at = scan.observed_at
    @expires_at = scan.observed_at + self.class.ttl_seconds
    @observation_clock = scan.observation_clock

    if server_time >= @expires_at
      @freshness = STALE
      @historical = historical_payload(scan)
      return
    end

    @freshness = FRESH
    @health_score = scan.health_score
    @status = self.class.band_status(scan.health_score) || "UNKNOWN"
    @recommendation = self.class.recommendation_for(@status)
    @recommendation = nil if observation_clock == "demo_seed"
    @flags = Array(scan.flags)
    @volume_usd = scan.volume_usd
    @reserve_in_usd = scan.reserve_in_usd
  end

  def valid_observation?(candidate)
    return false if candidate.nil?
    return false if candidate.observed_at.nil?
    return false unless self.class.acceptable_score?(candidate.health_score)

    true
  end

  def implausibly_future?(observed, at)
    observed > at + self.class.clock_skew_seconds
  end

  def historical_payload(candidate)
    band = self.class.band_status(candidate.health_score)
    {
      label: "last_valid_observation",
      observed_at: self.class.iso(candidate.observed_at),
      health_score: candidate.health_score,
      status: band,
      recommendation: self.class.recommendation_for(band),
      flags: Array(candidate.flags),
      volume_usd: candidate.volume_usd,
      reserve_in_usd: candidate.reserve_in_usd
    }
  end

  def note_degraded_refresh
    return unless pool&.last_refresh_failed_at

    newer_success = scan&.observed_at && scan.observed_at >= pool.last_refresh_failed_at
    return if newer_success

    @degraded_refresh = true
    @degraded_refresh_reason = pool.last_refresh_error
  end
end
