# frozen_string_literal: true

module Alerts
  # Compares a pool's newest observation with its own recent history and
  # returns the events worth telling someone about. Four rules, each with
  # thresholds in config/alert_rules.yml:
  #
  #   liquidity_drop    liquidity fell sharply from its recent peak
  #   price_move        price fell from its recent high or rose from its low
  #   went_quiet        a pool that was trading has stopped trading
  #   health_downgrade  the health score dropped into a worse band
  #
  # Detection is pure: it reads scans and returns Candidate structs. Saving
  # them, the cooldown, and delivery happen in Alerts::Recorder.
  class Detector
    Candidate = Struct.new(:kind, :severity, :title, :detail, :metrics, keyword_init: true)

    BAND_RANK = { "SAFE" => 0, "WARNING" => 1, "DANGER" => 2 }.freeze

    # scan: the newest observation. history: earlier scans of the same pool,
    # any order; only those inside each rule's window are used.
    def self.call(pool:, scan:, history:)
      new(pool, scan, history).candidates
    end

    def initialize(pool, scan, history)
      @pool = pool
      @scan = scan
      @history = history.reject { |row| row.id == scan.id || row.observed_at.nil? || row.observed_at >= scan.observed_at }
                        .sort_by(&:observed_at)
    end

    def candidates
      return [] if @history.empty? || @scan.observed_at.nil?

      [ liquidity_drop, price_move, went_quiet, health_downgrade ].compact
    end

    private

    def liquidity_drop
      rule = Rules.for(:liquidity_drop)
      current = @scan.reserve_in_usd
      window = within(rule["window_minutes"]).select { |row| row.reserve_in_usd }
      return nil if current.nil? || window.empty?

      peak = window.max_by(&:reserve_in_usd)
      return nil if peak.reserve_in_usd < rule["min_peak_usd"].to_d

      drop = percent_change(peak.reserve_in_usd, current) * -1
      severity = grade(drop, rule["warning_drop_pct"], rule["critical_drop_pct"])
      return nil unless severity

      Candidate.new(
        kind: "liquidity_drop",
        severity: severity,
        title: severity == "critical" ? "Liquidity pulled" : "Liquidity falling",
        detail: "Liquidity fell #{pct(drop)} from #{usd(peak.reserve_in_usd)} to #{usd(current)} " \
                "in #{minutes_between(peak.observed_at, @scan.observed_at)}.",
        metrics: {
          drop_pct: drop.round(1).to_f,
          from_usd: peak.reserve_in_usd.to_f,
          to_usd: current.to_f,
          window_minutes: rule["window_minutes"]
        }
      )
    end

    def price_move
      rule = Rules.for(:price_move)
      current = @scan.price_usd
      window = within(rule["window_minutes"]).select { |row| row.price_usd&.positive? }
      return nil if current.nil? || window.empty?

      high = window.max_by(&:price_usd)
      low = window.min_by(&:price_usd)
      fall = percent_change(high.price_usd, current) * -1
      rise = percent_change(low.price_usd, current)
      direction, move, reference = fall >= rise ? [ "down", fall, high ] : [ "up", rise, low ]

      severity = grade(move, rule["warning_move_pct"], rule["critical_move_pct"])
      return nil unless severity

      verb = direction == "down" ? "fell" : "rose"
      Candidate.new(
        kind: "price_move",
        severity: severity,
        title: direction == "down" ? "Price crashing" : "Price spiking",
        detail: "Price #{verb} #{pct(move)} from #{price(reference.price_usd)} to #{price(current)} " \
                "in #{minutes_between(reference.observed_at, @scan.observed_at)}.",
        metrics: {
          direction: direction,
          move_pct: move.round(1).to_f,
          from_usd: reference.price_usd.to_f,
          to_usd: current.to_f,
          window_minutes: rule["window_minutes"]
        }
      )
    end

    # Fires on the transition only: the previous observation still had trades
    # in its 30-minute window and this one has none.
    def went_quiet
      rule = Rules.for(:went_quiet)
      previous = @history.last
      return nil if @scan.trades_m30.nil? || previous&.trades_m30.nil?
      return nil unless @scan.trades_m30.zero? && previous.trades_m30.positive?

      hourly = (@scan.trades_h24 || previous.trades_h24).to_f / 24
      return nil if hourly < rule["min_trades_per_hour"].to_f

      Candidate.new(
        kind: "went_quiet",
        severity: "warning",
        title: "Trading stopped",
        detail: "No trades in the last 30 minutes, after about #{hourly.round} trades an hour over the past day.",
        metrics: { trades_m30: 0, trades_per_hour_24h: hourly.round(1) }
      )
    end

    def health_downgrade
      return nil unless Rules.for(:health_downgrade)["enabled"]

      previous = @history.last
      before = PoolAssessment.band_status(previous&.health_score)
      after = PoolAssessment.band_status(@scan.health_score)
      return nil unless before && after && BAND_RANK[after] > BAND_RANK[before]

      Candidate.new(
        kind: "health_downgrade",
        severity: after == "DANGER" ? "critical" : "warning",
        title: "Health score now #{after}",
        detail: "Health score dropped from #{previous.health_score} (#{before}) to #{@scan.health_score} (#{after}).",
        metrics: { from_score: previous.health_score, to_score: @scan.health_score, from_band: before, to_band: after }
      )
    end

    def within(minutes)
      since = @scan.observed_at - minutes.to_i.minutes
      @history.select { |row| row.observed_at >= since }
    end

    def grade(value, warning, critical)
      return "critical" if value >= critical.to_d
      return "warning" if value >= warning.to_d

      nil
    end

    # Signed change from a to b, in percent of a.
    def percent_change(from, to)
      return 0.to_d if from.to_d.zero?

      (to.to_d - from.to_d) / from.to_d * 100
    end

    def pct(value)
      "#{value.round}%"
    end

    def usd(value)
      ActiveSupport::NumberHelper.number_to_currency(value.to_f.round, precision: 0)
    end

    def price(value)
      number = value.to_f
      return "$#{format('%.4g', number)}" if number < 1

      ActiveSupport::NumberHelper.number_to_currency(number, precision: 2)
    end

    def minutes_between(from, to)
      minutes = ((to - from) / 60.0).round
      minutes < 1 ? "under a minute" : ActionController::Base.helpers.pluralize(minutes, "minute")
    end
  end
end
