# frozen_string_literal: true

# Playwright helper for the polling scheduler UI.
#   rails runner script/e2e_polling.rb seed     fixtures plus two scheduler readings
#   rails runner script/e2e_polling.rb status N publish a scheduler status with N calls used
#   rails runner script/e2e_polling.rb clear    remove the status, so Rails' rotation resumes
require_relative "main_fixture_runtime"

command, arg = ARGV

def publish_status(calls)
  status = {
    updated_at: Time.current.utc.iso8601,
    budget_per_minute: 5,
    calls_last_minute: calls,
    paused_until: nil,
    demand_per_minute: 3.4,
    tracked: 42,
    networks: %w[eth solana],
    discovery_interval: 600,
    tiers: [
      { name: "busy", label: "Busy", interval: 60, count: 6, rule: "60+ trades or $50,000+ volume in the last hour, or under 60 minutes old" },
      { name: "active", label: "Active", interval: 180, count: 12, rule: "6+ trades in the last hour" },
      { name: "quiet", label: "Quiet", interval: 600, count: 18, rule: "at least one trade in the last day" },
      { name: "dormant", label: "Dormant", interval: 1800, count: 6, rule: "no trades in the last day" }
    ]
  }
  REDIS_POOL.with { |redis| redis.set(PollSchedule::STATUS_KEY, status.to_json, ex: 300) }
end

case command
when "seed"
  MainFixture.reset!
  observed = Time.current - 60
  [ [ "0xe2ebusy", "BUSY / WETH", 60, "busy" ], [ "0xe2edormant", "SLEEPY / WETH", 1800, "dormant" ] ].each do |address, name, interval, tier|
    pool = Pool.find_or_create_by_identity!(network_id: "eth", pool_address: address, pool_name: name)
    ObservationRecorder.record!(
      pool: pool, volume_usd: 4_000, reserve_in_usd: 120_000, health_score: 88, flags: [],
      observed_at: observed, observation_clock: "worker_fetch", processed_at: observed,
      poll_interval_seconds: interval, poll_tier: tier
    )
  end
  publish_status(2)
when "status"
  publish_status(arg.to_i)
when "clear"
  REDIS_POOL.with { |redis| redis.del(PollSchedule::STATUS_KEY) }
end
puts "e2e polling #{command}"
