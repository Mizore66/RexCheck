# frozen_string_literal: true

module Alerts
  # Runs the detector for a newly recorded observation and saves what it finds.
  # Called by ObservationRecorder inside the pool lock, so two observations of
  # the same pool can never race each other into duplicate alerts.
  #
  # Cooldown: a rule that fired for this pool within the cooldown stays silent
  # unless the new event is more severe than the one it already sent.
  class Recorder
    # The longest rule window, plus a little, bounds the history read.
    def self.history_window
      windows = %w[liquidity_drop price_move].map { |rule| Rules.for(rule)["window_minutes"].to_i }
      (windows.max + 5).minutes
    end

    def self.call(pool:, scan:)
      history = pool.pool_scans
                    .where(observed_at: (scan.observed_at - history_window)...scan.observed_at)
                    .order(:observed_at)
                    .to_a
      Detector.call(pool: pool, scan: scan, history: history).filter_map do |candidate|
        next if cooling_down?(pool, candidate, scan.observed_at)

        alert = pool.pool_alerts.create!(
          pool_scan: scan,
          kind: candidate.kind,
          severity: candidate.severity,
          title: candidate.title,
          detail: candidate.detail,
          metrics: candidate.metrics,
          observed_at: scan.observed_at
        )
        AssessmentLog.emit(
          "alert_raised",
          network_id: pool.network_id,
          pool_address: pool.pool_address,
          kind: alert.kind,
          severity: alert.severity,
          observed_at: PoolAssessment.iso(alert.observed_at)
        )
        alert
      end
    end

    def self.cooling_down?(pool, candidate, observed_at)
      last = pool.pool_alerts
                 .where(kind: candidate.kind, observed_at: (observed_at - Rules.cooldown)..observed_at)
                 .order(observed_at: :desc)
                 .first
      return false unless last

      PoolAlert.severity_rank(candidate.severity) <= PoolAlert.severity_rank(last.severity)
    end
  end
end
