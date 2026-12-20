class PoolIngestionJob < ApplicationJob
  queue_as :default

  REDIS_QUEUE_KEY = "rexcheck:raw_pools"
  # The worker's tiers run from 60s to 1800s. Anything outside this range is
  # not a cadence we trust to stretch a reading's shelf life, so it is dropped.
  POLL_INTERVAL_RANGE = (30..3600)
  class_attribute :redis_pool, instance_accessor: false

  def perform
    self.class.queue_redis.with do |redis|
      processed_count = 0
      200.times do
        raw = redis.lpop(REDIS_QUEUE_KEY)
        break unless raw

        begin
          payload = JSON.parse(raw, symbolize_names: true)
          process_pool(payload)
        rescue JSON::ParserError => e
          AssessmentLog.emit("observation_rejected", reason: "invalid_json", detail: e.message)
        rescue StandardError => e
          AssessmentLog.emit("observation_rejected", reason: "processing_error", detail: e.class.name)
        end
        processed_count += 1
      end

      if processed_count == 200 && redis.llen(REDIS_QUEUE_KEY).positive?
        PoolIngestionJob.perform_later
      end
    end
  end

  def self.queue_redis
    redis_pool || REDIS_POOL
  end

  private

  def process_pool(payload)
    attrs = payload[:attributes].is_a?(Hash) ? payload[:attributes].deep_symbolize_keys : {}
    if attrs[:reserve_in_usd].nil? && !payload[:reserve_in_usd].nil?
      attrs = attrs.merge(reserve_in_usd: payload[:reserve_in_usd], volume_usd: payload[:volume_usd] || attrs[:volume_usd])
    end

    pool_address = attrs[:address].presence || payload[:pool_address].presence
    network_id = extract_network(payload)
    unless pool_address.present? && network_id.present?
      AssessmentLog.emit("observation_rejected", reason: "missing_identity")
      return
    end

    validation = ObservationValidator.validate(
      attrs,
      observed_at: payload[:observed_at],
      observation_clock: payload[:observation_clock],
      at: Time.current
    )
    unless validation.ok
      AssessmentLog.emit(
        "observation_rejected",
        reason: validation.error,
        network_id: network_id,
        pool_address: pool_address
      )
      return
    end

    result = score_attributes(attrs)
    unless result
      AssessmentLog.emit("observation_rejected", reason: "scoring_failure", network_id: network_id, pool_address: pool_address)
      return
    end

    pool = Pool.find_or_create_by_identity!(
      network_id: network_id,
      pool_address: pool_address,
      pool_name: attrs[:name] || payload[:pool_name] || "Unknown Pool",
      base_token_address: dig_token_address(attrs, :base_token),
      quote_token_address: dig_token_address(attrs, :quote_token)
    )
    TokenSymbolExtractor.assign!(pool, TokenSymbolExtractor.from_payload(payload))

    ObservationRecorder.record!(
      pool: pool,
      volume_usd: validation.volume_usd,
      reserve_in_usd: validation.reserve_in_usd,
      health_score: result.health_score,
      flags: result.flags,
      **poll_cadence(payload),
      observed_at: validation.observed_at,
      observation_clock: validation.observation_clock,
      processed_at: Time.current,
      attributes: attrs
    )
  end

  def poll_cadence(payload)
    interval = Integer(payload[:poll_interval_seconds], exception: false)
    return {} unless interval && POLL_INTERVAL_RANGE.cover?(interval)

    tier = payload[:poll_tier].to_s
    { poll_interval_seconds: interval, poll_tier: PollSchedule.tier_label(tier) ? tier : nil }
  end

  def score_attributes(attrs)
    result = RiskCalculator.new(attributes: attrs).call
    return nil unless PoolAssessment.acceptable_score?(result.health_score)

    result
  rescue StandardError => e
    AssessmentLog.emit("observation_rejected", reason: "scoring_failure", detail: e.class.name)
    nil
  end

  def extract_network(payload)
    payload.dig(:relationships, :network, :data, :id).presence ||
      payload[:network_id].presence ||
      payload[:network].presence
  end

  def dig_token_address(attrs, token_key)
    attrs.dig(token_key, :address) || attrs[:"#{token_key}_address"]
  end
end
