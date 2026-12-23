# frozen_string_literal: true

require "test_helper"

class DashboardAndQueriesTest < ActionDispatch::IntegrationTest
  setup do
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "180"
    @now = Time.utc(2026, 6, 1, 12, 0, 0)
  end

  test "dashboard renders no data and stale without a current safe score" do
    missing = create_pool!(network: "solana", address: "MissingPool111111111111111111111111", pool_name: "Missing")
    stale = create_pool!(network: "eth", address: "0xstaledash", pool_name: "Stale Pool")
    record_observation!(stale, observed_at: @now - 1.hour, score: 100, reserve: 80_000)
    fresh = create_pool!(network: "eth", address: "0xfreshdash", pool_name: "Fresh Pool")
    record_observation!(fresh, observed_at: @now, score: 80, reserve: 80_000)

    travel_to @now + 30 do
      get "/board"
    end
    assert_response :success
    assert_match "NO DATA", response.body
    assert_match "STALE", response.body
    assert_match "not a current assessment", response.body
    assert_match "Fresh Pool", response.body
    assert_no_match(/Missing Pool[\s\S]{0,200}SAFE/, response.body)
    assert_match missing.pool_address, response.body
  end

  test "latest scan reads stay bounded from 1 pool to 50 pools" do
    create_network_pools(1, networks: ["eth"])
    one = query_count { get "/board" }
    PoolScan.delete_all
    Pool.delete_all
    create_network_pools(50, networks: ["eth"])
    many = query_count { get "/board" }
    assert_operator many - one, :<=, 3, "query counts one=#{one} many=#{many}"
  end

  test "network count does not add a query per network" do
    create_network_pools(4, networks: ["eth"])
    one_network = query_count { get "/board" }
    PoolScan.delete_all
    Pool.delete_all
    create_network_pools(4, networks: %w[eth base solana arbitrum])
    four_networks = query_count { get "/board" }
    assert_operator (four_networks - one_network).abs, :<=, 2, "queries one_network=#{one_network} four=#{four_networks}"
  end

  test "analyze does not load latest scans one pool at a time" do
    8.times do |index|
      pool = create_pool!(network: "eth", address: "0xanalyze#{index}", base_token_symbol: "LOAD", quote_token_symbol: "USDC")
      record_observation!(pool, observed_at: @now, score: 80, reserve: 80_000)
    end
    queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      queries << payload[:sql].to_s
    end
    travel_to @now + 5 do
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        get "/analyze", params: { symbol: "LOAD" }
        assert_response :success
      end
    end
    per_row = queries.count { |sql| sql.match?(/pool_scans.+LIMIT 1|WHERE "pool_scans"\."id" = \$\d+|WHERE "pool_scans"\."id" = \d+/) }
    assert_operator per_row, :<=, 1, queries.grep(/pool_scans/).join("\n")
  end

  def query_count
    queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql].to_s
      next if payload[:name] == "SCHEMA"
      next if sql.match?(/\A(?:BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)/i)
      next if sql.include?("pg_") || sql.include?("schema_migrations")
      queries << sql
    end
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    queries.size
  end

  def create_network_pools(count, networks:)
    count.times do |index|
      network = networks[index % networks.length]
      pool = create_pool!(network: network, address: "#{network}-pool-#{index}-#{SecureRandom.hex(4)}")
      record_observation!(pool, observed_at: @now, score: 80, reserve: 10_000 + index, volume: 100 + index)
    end
  end
end
