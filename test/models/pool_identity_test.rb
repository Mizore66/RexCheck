# frozen_string_literal: true

require "test_helper"

class PoolIdentityTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  teardown do
    PoolScan.where(pool_id: Pool.where(pool_address: ["SharedAddr", "SoLAcase", "solacase"]).select(:id)).delete_all
    Pool.where(pool_address: ["SharedAddr", "SoLAcase", "solacase"]).delete_all
  end

  test "the same address on two networks stays two pools" do
    eth = Pool.find_or_create_by_identity!(network_id: "eth", pool_address: "SharedAddr", pool_name: "Eth")
    sol = Pool.find_or_create_by_identity!(network_id: "solana", pool_address: "SharedAddr", pool_name: "Sol")
    refute_equal eth.id, sol.id
    assert_equal 2, Pool.where(pool_address: "SharedAddr").count
  end

  test "solana addresses are case sensitive" do
    upper = Pool.create!(network_id: "solana", pool_address: "SoLAcase", pool_name: "Upper")
    lower = Pool.create!(network_id: "solana", pool_address: "solacase", pool_name: "Lower")
    refute_equal upper.id, lower.id
  end

  test "concurrent creates of one identity collapse to one row" do
    barrier = Queue.new
    errors = []
    error_lock = Mutex.new
    threads = 2.times.map do |index|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          barrier << true
          sleep 0.05 until barrier.size >= 2
          Pool.find_or_create_by_identity!(network_id: "solana", pool_address: "SharedAddr", pool_name: "T#{index}")
        end
      rescue StandardError => e
        error_lock.synchronize { errors << e }
      end
    end
    threads.each(&:join)
    assert errors.empty?, errors.map { |error| "#{error.class}: #{error.message}" }.join("\n")
    assert_equal 1, Pool.where(network_id: "solana", pool_address: "SharedAddr").count
  end
end
