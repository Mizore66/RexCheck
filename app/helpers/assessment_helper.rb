# frozen_string_literal: true

module AssessmentHelper
  TONES = { "SAFE" => "safe", "WARNING" => "warning", "DANGER" => "danger" }.freeze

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

  def freshness_note(assessment)
    note = case assessment.freshness
           when PoolAssessment::FRESH
             "Current until #{assessment.expires_at.utc.strftime('%H:%M:%S')} UTC."
           when PoolAssessment::STALE
             "Stale, not a current assessment. Last observed #{assessment.observed_at.utc.strftime('%Y-%m-%d %H:%M:%S')} UTC."
           else
             "No data yet."
           end
    if assessment.degraded_refresh
      note += " Refresh delayed"
      note += " (#{assessment.degraded_refresh_reason})" if assessment.degraded_refresh_reason.present?
      note += "."
    end
    note
  end

  def demo_data?(pool, assessment)
    return true if assessment.observation_clock == "demo_seed"

    assessment.observation_clock.nil? && pool.pool_name.to_s.start_with?("Demo ")
  end

  def historical_note(assessment)
    return unless assessment.stale? && assessment.historical

    history = assessment.historical
    "Last valid score was #{history[:health_score]} (#{history[:status]}). It is history, not a current reading."
  end

  def gecko_pool_url(pool)
    "https://www.geckoterminal.com/#{pool.network_id}/pools/#{pool.pool_address}"
  end
end
