# frozen_string_literal: true

require "test_helper"

# Freshness follows the worker's polling cadence, and Rails stands down
# while the worker's scheduler is running.
class PollCadenceTest < ActiveSupport::TestCase
  class MemoryQueue
    def initialize(items) = @items = items.dup
    def with = yield(self)
    def lpop(_key) = @items.shift
    def llen(_key) = @items.length
  end

  OBSERVED = Time.utc(2026, 6, 1, 12, 0, 0)

  setup do
    @previous_ttl = ENV["REXCHECK_FRESHNESS_TTL_SECONDS"]
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "180"
    @previous_queue = PoolIngestionJob.redis_pool
    @previous_client = UpdateExistingPoolsJob.client
    ENV["DEXGUARD_USE_HEURISTIC_SCORE"] = "true"
    @pool = create_pool!(network: "eth", address: "0xcadence")
  end

  teardown do
    @previous_ttl ? ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = @previous_ttl : ENV.delete("REXCHECK_FRESHNESS_TTL_SECONDS")
    PoolIngestionJob.redis_pool = @previous_queue
    UpdateExistingPoolsJob.client = @previous_client
  end

  def record_with_cadence!(interval, tier, observed_at: OBSERVED)
    ObservationRecorder.record!(
      pool: @pool, volume_usd: 1_000, reserve_in_usd: 90_000, health_score: 90, flags: [],
      observed_at: observed_at, observation_clock: "worker_fetch", processed_at: observed_at,
      poll_interval_seconds: interval, poll_tier: tier
    )
  end

  def assessment_at(time)
    PoolAssessment.for_pool(@pool.reload, at: time)
  end

  # -- shelf life ------------------------------------------------------------

  test "a dormant pool checked every 30 minutes stays current until its next check plus grace" do
    record_with_cadence!(1800, "dormant")

    assert assessment_at(OBSERVED + 31.minutes).fresh?
    stale = assessment_at(OBSERVED + 32.minutes)
    assert stale.stale?, "a missed check must make the reading stale"
    assert_equal 1920, stale.ttl_seconds
    assert_equal OBSERVED + 32.minutes, stale.expires_at
  end

  test "busy pools keep the base TTL, which already covers their one minute cadence" do
    record_with_cadence!(60, "busy")
    assessment = assessment_at(OBSERVED + 1.minute)
    assert_equal 180, assessment.ttl_seconds
    assert assessment_at(OBSERVED + 3.minutes).stale?
  end

  test "readings without a cadence keep the old fixed TTL" do
    record_observation!(@pool, observed_at: OBSERVED)
    assessment = assessment_at(OBSERVED + 1.minute)
    assert_equal 180, assessment.ttl_seconds
    assert_nil assessment.poll_interval_seconds
    assert assessment_at(OBSERVED + 3.minutes).stale?
  end

  test "the API reports the cadence and shelf life additively" do
    record_with_cadence!(600, "quiet")
    json = assessment_at(OBSERVED + 1.minute).as_json
    assert_equal 600, json[:poll_interval_seconds]
    assert_equal "quiet", json[:poll_tier]
    assert_equal 720, json[:ttl_seconds]
    assert_equal "2026-06-01T12:12:00Z", json[:expires_at]
  end

  test "the life bar drains over the reading's own shelf life" do
    record_with_cadence!(1800, "dormant")
    helper = Object.new.extend(LifeHelper)
    assert_equal "--life: 0.5", helper.life_style(assessment_at(OBSERVED + 16.minutes), at: OBSERVED + 16.minutes)
  end

  # -- ingestion -------------------------------------------------------------

  def payload(extra = {})
    {
      network_id: "eth",
      pool_address: "0xcadence",
      observed_at: OBSERVED.iso8601,
      observation_clock: "worker_fetch",
      attributes: {
        address: "0xcadence",
        name: "Cadence",
        reserve_in_usd: "90000",
        volume_usd: { h24: "1000" },
        pool_created_at: "2020-01-01T00:00:00Z"
      }
    }.merge(extra)
  end

  def ingest(*payloads)
    PoolIngestionJob.redis_pool = MemoryQueue.new(payloads.map(&:to_json))
    travel_to(OBSERVED + 10) { PoolIngestionJob.perform_now }
    @pool.reload.latest_scan
  end

  test "the worker's cadence is stored with the reading" do
    scan = ingest(payload(poll_interval_seconds: 600, poll_tier: "quiet"))
    assert_equal 600, scan.poll_interval_seconds
    assert_equal "quiet", scan.poll_tier
  end

  test "an implausible cadence is dropped rather than stretching the shelf life" do
    scan = ingest(payload(poll_interval_seconds: 86_400, poll_tier: "quiet"))
    assert_nil scan.poll_interval_seconds
    assert_nil scan.poll_tier

    scan = ingest(payload(observed_at: (OBSERVED + 60).iso8601, poll_interval_seconds: "soon", poll_tier: "busy"))
    assert_nil scan.poll_interval_seconds
  end

  test "an unknown tier name is not stored" do
    scan = ingest(payload(poll_interval_seconds: 180, poll_tier: "<script>"))
    assert_equal 180, scan.poll_interval_seconds
    assert_nil scan.poll_tier
  end

  # -- handoff between Rails and the worker ------------------------------------

  class ExplodingClient
    def fetch_pool(*) = raise("Rails must not call GeckoTerminal while the scheduler runs")
  end

  test "while the scheduler runs, Rails hands it every pool and makes no API call" do
    other = create_pool!(network: "solana", address: "SoLCaseSensitive")
    publish_scheduler_status
    UpdateExistingPoolsJob.client = ExplodingClient.new

    UpdateExistingPoolsJob.perform_now

    expected = Pool.pluck(:network_id, :pool_address).map { |network, address| "#{network}:#{address}" }
    assert_equal expected.sort, poll_redis.smembers(PollSchedule::TRACKED_POOLS_KEY).sort
    assert_includes expected, "solana:SoLCaseSensitive"
    assert_nil other.reload.last_refresh_error
  end

  test "without the scheduler Rails refreshes pools itself as before" do
    calls = []
    UpdateExistingPoolsJob.client = Struct.new(:calls) do
      def fetch_pool(network:, address:)
        calls << [ network, address ]
        GeckoTerminalClient::Result.new(ok: false, error: "http_5xx", http_status: 500, retry_after: nil, attributes: nil, observed_at: nil)
      end
    end.new(calls)

    UpdateExistingPoolsJob.perform_now

    assert_includes calls, [ "eth", "0xcadence" ]
    assert_empty poll_redis.smembers(PollSchedule::TRACKED_POOLS_KEY)
  end

  test "status parses the worker's JSON and survives garbage" do
    publish_scheduler_status(calls: 4, budget: 5, demand: 7.5, paused_until: Time.current + 30)
    status = PollSchedule.status
    assert_equal 4, status.calls_last_minute
    assert status.over_budget?
    assert status.paused?
    assert_equal %w[busy active quiet dormant], status.tiers.map(&:name)
    assert_equal 40, status.tracked

    poll_redis.set(PollSchedule::STATUS_KEY, "{not json")
    assert_nil PollSchedule.status
    refute PollSchedule.running?
  end

  test "a Redis outage reads as not running" do
    broken = Object.new
    def broken.with = raise(Redis::CannotConnectError)
    PollSchedule.redis_pool = broken
    assert_nil PollSchedule.status
    assert_nothing_raised { PollSchedule.track!([ @pool ]) }
  end
end
