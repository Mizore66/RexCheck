# frozen_string_literal: true

module AssessmentHelper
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

  def status_badge_class(assessment)
    return "badge-unknown" unless assessment.fresh?

    case assessment.status
    when "SAFE" then "badge-safe"
    when "WARNING" then "badge-warning"
    when "DANGER" then "badge-danger"
    else "badge-unknown"
    end
  end

  def score_text_class(assessment)
    return "score-unknown" unless assessment.fresh?

    case assessment.status
    when "SAFE" then "score-safe"
    when "WARNING" then "score-warning"
    when "DANGER" then "score-danger"
    else "score-unknown"
    end
  end

  def heatmap_cell_class(assessment)
    return "heatmap-stale" if assessment.stale?
    return "heatmap-empty" unless assessment.fresh?

    case assessment.status
    when "SAFE" then "heatmap-safe"
    when "WARNING" then "heatmap-warning"
    when "DANGER" then "heatmap-danger"
    else "heatmap-empty"
    end
  end

  def freshness_note(assessment)
    note = case assessment.freshness
           when PoolAssessment::FRESH
             "Current · expires #{assessment.expires_at.utc.strftime('%H:%M:%S')} UTC"
           when PoolAssessment::STALE
             "Stale · last observed #{assessment.observed_at.utc.strftime('%Y-%m-%d %H:%M:%S')} UTC · not a current assessment"
           else
             "No data"
           end
    if assessment.degraded_refresh
      note += " · Refresh delayed"
      note += " (#{assessment.degraded_refresh_reason})" if assessment.degraded_refresh_reason.present?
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
    "Historical last valid score #{history[:health_score]} (#{history[:status]}) — not current"
  end
end
