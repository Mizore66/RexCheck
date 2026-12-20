# frozen_string_literal: true

# The readings kept with each observation besides score, liquidity and volume:
# price and trade activity, taken from a GeckoTerminal pool payload.
#
# GeckoTerminal reports trade counts in rolling windows (5m, 15m, 30m, 1h, 6h,
# 24h) but no last-trade timestamp. last_trade_at is therefore an estimate with
# the precision of the smallest window that had a trade: if the 5-minute window
# had trades, a trade happened within 5 minutes of the observation. If no
# window had any, the previous observation's estimate is kept.
class ObservationReadings
  WINDOWS = [ [ :m5, 0 ], [ :m15, 5.minutes ], [ :m30, 15.minutes ], [ :h1, 30.minutes ], [ :h6, 1.hour ], [ :h24, 6.hours ] ].freeze

  def self.from_attributes(attrs, observed_at:, previous_scan: nil)
    new(attrs, observed_at, previous_scan).to_h
  end

  def initialize(attrs, observed_at, previous_scan)
    @attrs = attrs.is_a?(Hash) ? attrs.deep_symbolize_keys : {}
    @observed_at = observed_at
    @previous_scan = previous_scan
  end

  def to_h
    {
      price_usd: decimal(@attrs[:base_token_price_usd]),
      trades_m5: trades(:m5),
      trades_m30: trades(:m30),
      trades_h1: trades(:h1),
      trades_h24: trades(:h24),
      last_trade_at: last_trade_at
    }
  end

  private

  def trades(window)
    bucket = @attrs.dig(:transactions, window)
    return nil unless bucket.is_a?(Hash)

    bucket[:buys].to_i + bucket[:sells].to_i
  end

  # Upper bound on how long ago the last trade was, as a time: the start of
  # the gap between the observation and the first window that saw a trade.
  def last_trade_at
    return nil if @observed_at.nil?

    WINDOWS.each do |window, gap|
      count = trades(window)
      return @observed_at - gap if count&.positive?
    end
    @previous_scan&.last_trade_at
  end

  def decimal(value)
    return nil if value.nil?

    number = BigDecimal(value.to_s)
    number.positive? ? number : nil
  rescue ArgumentError, TypeError
    nil
  end
end
