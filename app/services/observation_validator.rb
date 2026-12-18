# frozen_string_literal: true

# Accepts a provider payload only when identity-adjacent market fields and the
# observation clock are usable. Missing or non-finite numbers are rejected.
# A legitimate zero is kept. Nothing is coerced to zero.
class ObservationValidator
  CLOCKS = %w[worker_fetch rails_fetch].freeze

  Result = Struct.new(
    :ok, :error, :volume_usd, :reserve_in_usd, :observed_at, :observation_clock,
    keyword_init: true
  )

  def self.validate(attributes, observed_at:, observation_clock:, at:)
    attrs = attributes.is_a?(Hash) ? attributes.deep_symbolize_keys : {}
    time = parse_time(observed_at)
    return failure("missing_observed_at") if time.nil?
    return failure("implausible_future_observed_at") if time > at + PoolAssessment.clock_skew_seconds
    return failure("invalid_observation_clock") unless CLOCKS.include?(observation_clock.to_s)

    reserve = finite_non_negative(attrs[:reserve_in_usd])
    return failure("invalid_reserve") if reserve.nil?

    volume = volume_h24(attrs[:volume_usd])
    return failure("invalid_volume") if volume.nil?

    Result.new(
      ok: true,
      error: nil,
      volume_usd: volume,
      reserve_in_usd: reserve,
      observed_at: time,
      observation_clock: observation_clock.to_s
    )
  end

  def self.failure(error)
    Result.new(ok: false, error: error, volume_usd: nil, reserve_in_usd: nil, observed_at: nil, observation_clock: nil)
  end

  def self.parse_time(value)
    return nil if value.nil?
    return nil if value.is_a?(String) && value.strip.empty?

    parsed = value.is_a?(Time) || value.is_a?(ActiveSupport::TimeWithZone) ? value : Time.iso8601(value.to_s)
    parsed.utc.change(usec: 0)
  rescue ArgumentError, TypeError
    nil
  end

  def self.finite_non_negative(value)
    return nil if value.nil?
    return nil if value.is_a?(String) && value.strip.empty?

    number = Float(value)
    return nil unless number.finite? && number >= 0

    number
  rescue ArgumentError, TypeError
    nil
  end

  def self.volume_h24(value)
    if value.is_a?(Hash)
      finite_non_negative(value.deep_symbolize_keys[:h24])
    else
      finite_non_negative(value)
    end
  end
end
