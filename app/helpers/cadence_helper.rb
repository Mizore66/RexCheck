# frozen_string_literal: true

# How often a pool is checked, in words a person reads at a glance.
module CadenceHelper
  def interval_phrase(seconds)
    seconds = seconds.to_i
    return "#{seconds} s" if seconds < 60
    return "#{seconds / 60} min" if (seconds % 60).zero? && seconds < 3600

    distance_of_time_in_words(seconds)
  end

  # "Checked every 1 min · Busy" for a reading the scheduler took,
  # "Checked in rotation" for one from Rails' fallback refresh.
  def cadence_label(assessment)
    return nil unless assessment.observed_at

    interval = assessment.poll_interval_seconds
    return "Checked in rotation" unless interval

    [ "Checked every #{interval_phrase(interval)}", PollSchedule.tier_label(assessment.poll_tier) ].compact.join(" · ")
  end

  def cadence_title(assessment)
    return nil unless assessment.poll_interval_seconds

    "The worker checks this pool every #{interval_phrase(assessment.poll_interval_seconds)}, " \
      "so this reading stays current for #{interval_phrase(assessment.ttl_seconds)}."
  end
end
