# frozen_string_literal: true

module AssessmentHelper
  TONES = { "SAFE" => "safe", "WARNING" => "warning", "DANGER" => "danger" }.freeze

  NETWORK_NAMES = {
    "eth" => "Ethereum",
    "solana" => "Solana",
    "base" => "Base",
    "arbitrum" => "Arbitrum",
    "polygon_pos" => "Polygon",
    "bsc" => "BNB Chain",
    "avalanche" => "Avalanche",
    "optimism" => "Optimism"
  }.freeze

  FLAG_LABELS = {
    "critical_low_liquidity" => "Very low liquidity",
    "wash_trading_suspected" => "Possible wash trading",
    "unseasoned_pool" => "Brand-new pool"
  }.freeze

  ADVICE = {
    "TRADE_WITH_CAUTION" => "Trade with caution",
    "MONITOR_CLOSELY" => "Monitor closely",
    "DO_NOT_TRADE" => "Do not trade"
  }.freeze

  def assessment_for(pool, at: Time.current)
    PoolAssessment.for_pool(pool, at: at)
  end

  def current_status_label(assessment)
    case assessment.freshness
    when PoolAssessment::FRESH then assessment.status
    when PoolAssessment::STALE then "STALE"
    else "NO DATA"
    end
  end

  def current_score_label(assessment)
    assessment.fresh? ? assessment.health_score : "—"
  end

  # One word that drives colour and shape in the CSS: safe, warning, danger,
  # stale or none. The freshness controller sets the same attribute when a
  # reading expires in the browser.
  def assessment_tone(assessment)
    return "stale" if assessment.stale?
    return "none" unless assessment.fresh?

    TONES.fetch(assessment.status, "none")
  end

  def status_tone(status)
    return "stale" if status == "STALE"

    TONES.fetch(status, "none")
  end

  def usd(value)
    "$#{number_with_delimiter(value.to_f.round(0))}"
  end

  def current_usd(assessment, field)
    assessment.fresh? ? usd(assessment.public_send(field)) : "—"
  end

  def ttl_phrase(seconds = PoolAssessment.ttl_seconds)
    return pluralize(seconds / 60, "minute") if (seconds % 60).zero?

    pluralize(seconds, "second")
  end

  def network_name(network_id)
    NETWORK_NAMES.fetch(network_id.to_s) { network_id.to_s.humanize }
  end

  def flag_label(flag)
    FLAG_LABELS.fetch(flag.to_s) { flag.to_s.humanize }
  end

  # Plain advice for one pool. Demo readings and readings that are not
  # current get none, matching the API's null recommendation.
  def advice_label(assessment)
    ADVICE[assessment.recommendation] if assessment.fresh?
  end

  # Shown when the pool has no name: a short address a person can still
  # tell apart, instead of the whole machine string.
  def pool_label(pool)
    return pool.pool_name if pool.pool_name.present?

    address = pool.pool_address.to_s
    address.length > 12 ? "Pool #{address[0, 6]}…#{address[-4, 4]}" : "Pool #{address}"
  end

  def freshness_note(assessment)
    case assessment.freshness
    when PoolAssessment::FRESH
      "Current until #{assessment.expires_at.utc.strftime('%H:%M:%S')} UTC."
    when PoolAssessment::STALE
      "Stale, not a current assessment. Last checked #{distance_of_time_in_words(assessment.observed_at, assessment.server_time)} ago."
    else
      "No data yet."
    end
  end

  def demo_data?(pool, assessment)
    return true if assessment.observation_clock == "demo_seed"

    assessment.observation_clock.nil? && pool.pool_name.to_s.start_with?("Demo ")
  end

  def historical_note(assessment)
    return unless assessment.stale? && assessment.historical

    history = assessment.historical
    "Last known score was #{history[:health_score]} (#{history[:status]}) before it expired."
  end

  def gecko_pool_url(pool)
    "https://www.geckoterminal.com/#{pool.network_id}/pools/#{pool.pool_address}"
  end
end
