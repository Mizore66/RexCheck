# frozen_string_literal: true

# An in-memory stand-in for the Redis keys PollSchedule reads and writes.
# Every test starts with the scheduler not running; tests that need it
# running publish a status with `publish_scheduler_status`.
class PollScheduleRedis
  attr_reader :strings, :sets

  def initialize
    @strings = {}
    @sets = Hash.new { |hash, key| hash[key] = Set.new }
  end

  def with
    yield self
  end

  def get(key) = strings[key]

  def set(key, value, **) = strings[key] = value

  def sadd(key, members)
    Array(members).each { |member| sets[key] << member }
  end

  def smembers(key) = sets[key].to_a
end

module PollScheduleTestHelper
  def self.included(base)
    base.setup { PollSchedule.redis_pool = PollScheduleRedis.new }
    base.teardown { PollSchedule.redis_pool = nil }
  end

  def poll_redis
    PollSchedule.redis_pool
  end

  def publish_scheduler_status(calls: 3, budget: 5, demand: 2.4, paused_until: nil, tiers: { busy: 4, active: 10, quiet: 20, dormant: 6 })
    intervals = { busy: 60, active: 180, quiet: 600, dormant: 1800 }
    poll_redis.set(PollSchedule::STATUS_KEY, {
      updated_at: Time.current.utc.iso8601,
      budget_per_minute: budget,
      calls_last_minute: calls,
      paused_until: paused_until&.utc&.iso8601,
      demand_per_minute: demand,
      tracked: tiers.values.sum,
      networks: %w[eth solana],
      discovery_interval: 600,
      tiers: tiers.map do |name, count|
        { name: name, label: name.to_s.capitalize, interval: intervals.fetch(name), count: count, rule: "rule for #{name}" }
      end
    }.to_json)
  end
end
