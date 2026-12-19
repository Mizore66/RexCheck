# frozen_string_literal: true

module LifeHelper
  # Fraction of the reading's shelf life left, for the --life CSS variable.
  def life_style(assessment, at: Time.current)
    return "--life: 0" unless assessment.fresh? && assessment.expires_at

    ttl = PoolAssessment.ttl_seconds.to_f
    left = (assessment.expires_at - at).to_f
    "--life: #{(left / ttl).clamp(0.0, 1.0).round(4)}"
  end
end
