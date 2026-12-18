# frozen_string_literal: true

require "test_helper"

# Two database connections write different observation times at once.
# The latest pointer and the last broadcast have to belong to the newer one.
class CompetingObservationTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @calls = []
    calls = @calls
    singleton = DashboardBroadcaster.singleton_class
    unless DashboardBroadcaster.respond_to?(:pool_updated_without_race_probe)
      singleton.class_eval { alias_method :pool_updated_without_race_probe, :pool_updated }
    end
    DashboardBroadcaster.define_singleton_method(:pool_updated) do |pool|
      scan = pool.reload.latest_scan
      calls << { observed_at: scan&.observed_at, score: scan&.health_score, scan_id: scan&.id }
      pool_updated_without_race_probe(pool)
    end
  end

  teardown do
    DashboardBroadcaster.define_singleton_method(:pool_updated) do |pool|
      pool_updated_without_race_probe(pool)
    end
    ids = Pool.where(pool_address: "0xrace").pluck(:id)
    Pool.where(id: ids).update_all(latest_scan_id: nil)
    PoolScan.where(pool_id: ids).delete_all
    Pool.where(id: ids).delete_all
  end

  test "two connections keep the pointer and the last broadcast on the newer observation" do
    pool = create_pool!(address: "0xrace", base_token_symbol: "RACE", quote_token_symbol: "USDC")
    early = Time.utc(2026, 6, 1, 12, 0, 0)
    late = early + 30.seconds
    ready = Queue.new
    start = Queue.new
    errors = Queue.new

    threads = [[early, 11], [late, 91]].map do |observed_at, score|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          record_observation!(Pool.find(pool.id), observed_at: observed_at, score: score, processed_at: observed_at)
        end
      rescue StandardError => e
        errors << e
      end
    end

    2.times { ready.pop }
    2.times { start << true }
    threads.each(&:join)
    flunk(errors.pop.full_message) unless errors.empty?

    winner = pool.reload.latest_scan
    assert_equal late, winner.observed_at
    assert_equal 91, winner.health_score
    assert_equal 2, pool.pool_scans.count
    assert_equal late, @calls.last[:observed_at]
    assert_equal 91, @calls.last[:score]
    assert_equal winner.id, @calls.last[:scan_id]
    assert @calls.none? { |call| call[:scan_id] != winner.id && @calls.index(call) > @calls.rindex { |item| item[:scan_id] == winner.id } }
  end
end
