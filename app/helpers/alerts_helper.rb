# frozen_string_literal: true

module AlertsHelper
  SEVERITY_TONES = { "critical" => "danger", "warning" => "warning" }.freeze
  SEVERITY_LABELS = { "critical" => "Critical", "warning" => "Warning" }.freeze

  def severity_tone(severity)
    SEVERITY_TONES.fetch(severity.to_s, "none")
  end

  def severity_label(severity)
    SEVERITY_LABELS.fetch(severity.to_s, severity.to_s.humanize)
  end

  def pool_page_path(pool)
    pool_path(network: pool.network_id, address: pool.pool_address)
  end

  # "14:05 UTC" today, "3 Jun 14:05 UTC" on another day.
  def alert_time(time, now: Time.current)
    utc = time.utc
    utc.to_date == now.utc.to_date ? utc.strftime("%H:%M UTC") : utc.strftime("%-d %b %H:%M UTC")
  end

  # Trade activity as a person reads it, from the rolling-window counts.
  def last_trade_phrase(scan)
    return "No trade data" unless scan&.observed_at && scan.trades_h24

    return "No trades in 24 hours" if scan.last_trade_at.nil? || scan.trades_h24.zero?

    gap = ((scan.observed_at - scan.last_trade_at) / 60).round
    return "Within 5 minutes" if gap <= 0

    "#{distance_of_time_in_words(gap.minutes)} or more before this reading"
  end

  def price_label(value)
    return "—" if value.nil?

    number = value.to_f
    number < 1 ? "$#{format('%.4g', number)}" : number_to_currency(number, precision: 2)
  end

  def telegram_available?
    Alerts::TelegramClient.configured?
  end
end
