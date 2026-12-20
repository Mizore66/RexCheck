# frozen_string_literal: true

# Rails' view of the ingestion worker's polling scheduler (worker/scheduler.py).
#
# The worker publishes its state to Redis every few seconds with a three
# minute expiry. While that key exists the worker is checking every tracked
# pool on its own cadence, so Rails stops calling GeckoTerminal itself (that
# would spend the same shared rate limit twice) and only hands over the list
# of pools it knows. If the worker stops, the key expires and Rails' own
# rotation (UpdateExistingPoolsJob) takes over again.
class PollSchedule
  STATUS_KEY = "rexcheck:scheduler:status"
  TRACKED_POOLS_KEY = "rexcheck:tracked_pools"
  TRACK_SLICE = 1000

  TIER_LABELS = {
    "busy" => "Busy",
    "active" => "Active",
    "quiet" => "Quiet",
    "dormant" => "Dormant"
  }.freeze

  Tier = Data.define(:name, :label, :interval, :count, :rule)

  Status = Data.define(
    :updated_at, :budget_per_minute, :calls_last_minute, :paused_until,
    :demand_per_minute, :tracked, :discovery_interval, :tiers
  ) do
    def paused?(at: Time.current)
      paused_until.present? && paused_until > at
    end

    # True when checking every tracked pool on time would take more calls
    # than the budget allows: some pools are then checked late and go stale.
    def over_budget?
      demand_per_minute > budget_per_minute
    end

    def as_json(*)
      {
        updated_at: PoolAssessment.iso(updated_at),
        budget_per_minute: budget_per_minute,
        calls_last_minute: calls_last_minute,
        demand_per_minute: demand_per_minute,
        paused_until: PoolAssessment.iso(paused_until),
        tracked: tracked,
        discovery_interval_seconds: discovery_interval,
        tiers: tiers.map { |tier| { name: tier.name, label: tier.label, interval_seconds: tier.interval, pools: tier.count, rule: tier.rule } }
      }
    end
  end

  cattr_accessor :redis_pool

  class << self
    # The scheduler's last published state, or nil when it is not running.
    def status
      raw = with_redis { |redis| redis.get(STATUS_KEY) }
      parse(raw) if raw
    end

    def running?
      !status.nil?
    end

    # Hand every pool Rails knows to the scheduler. New pools found by the
    # worker are already tracked; this adds pools that arrived another way.
    def track!(pools)
      members = pools.map { |pool| "#{pool.network_id}:#{pool.pool_address}" }
      with_redis do |redis|
        members.each_slice(TRACK_SLICE) { |slice| redis.sadd(TRACKED_POOLS_KEY, slice) }
      end
      members.size
    end

    def tier_label(name)
      TIER_LABELS[name.to_s]
    end

    private

    def parse(raw)
      data = JSON.parse(raw)
      tiers = Array(data["tiers"]).map do |tier|
        Tier.new(
          name: tier["name"].to_s,
          label: tier["label"].presence || tier_label(tier["name"]) || tier["name"].to_s.humanize,
          interval: tier["interval"].to_i,
          count: tier["count"].to_i,
          rule: tier["rule"].to_s
        )
      end
      Status.new(
        updated_at: time(data["updated_at"]),
        budget_per_minute: data["budget_per_minute"].to_f,
        calls_last_minute: data["calls_last_minute"].to_i,
        paused_until: time(data["paused_until"]),
        demand_per_minute: data["demand_per_minute"].to_f,
        tracked: data["tracked"].to_i,
        discovery_interval: data["discovery_interval"].to_i,
        tiers: tiers
      )
    rescue JSON::ParserError, TypeError
      nil
    end

    def time(value)
      Time.iso8601(value) if value.present?
    rescue ArgumentError
      nil
    end

    # Redis being down must not break a page: the scheduler then reads as
    # not running and Rails falls back to its own refresh.
    def with_redis(&block)
      (redis_pool || REDIS_POOL).with(&block)
    rescue Redis::BaseError, ConnectionPool::Error, Errno::ECONNREFUSED
      nil
    end
  end
end
