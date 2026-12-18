# frozen_string_literal: true

# Rehearses AlignPoolIdentityAndObservationTime on throwaway databases.
# This is a synthetic representative copy, not a production dump.
# The shared-address database is never repaired by deleting rows.
# A second database that never shared an address proves rollback still works.
#
#   bundle exec rails runner script/rehearse_identity_migration.rb

require "redis"
require Rails.root.join("db/migrate/20260501000001_align_pool_identity_and_observation_time.rb")

QUEUE_KEY = "rexcheck:migration_rehearsal:#{SecureRandom.hex(4)}"
LEGACY_PAYLOAD = {
  "legacy" => true,
  "observed_at" => nil,
  "queued_at" => "2020-01-01T00:00:00Z",
  "pool_address" => "SharedAddr"
}.to_json

def admin_config
  ActiveRecord::Base.connection_db_config.configuration_hash.merge(database: "postgres")
end

def rehearsal_config(name)
  ActiveRecord::Base.connection_db_config.configuration_hash.merge(database: name)
end

def recreate(name)
  ActiveRecord::Base.establish_connection(admin_config)
  conn = ActiveRecord::Base.connection
  conn.execute("SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = #{conn.quote(name)} AND pid <> pg_backend_pid()")
  conn.execute("DROP DATABASE IF EXISTS #{conn.quote_table_name(name)}")
  conn.execute("CREATE DATABASE #{conn.quote_table_name(name)}")
end

def install_legacy_schema
  conn = ActiveRecord::Base.connection
  conn.execute(<<~SQL)
    CREATE TABLE pools (
      id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
      network_id varchar NOT NULL,
      pool_address varchar NOT NULL,
      base_token_address varchar,
      quote_token_address varchar,
      created_at timestamp(6) NOT NULL,
      updated_at timestamp(6) NOT NULL,
      latest_scan_id uuid,
      pool_name varchar,
      base_token_symbol varchar,
      quote_token_symbol varchar
    );
    CREATE UNIQUE INDEX index_pools_on_pool_address ON pools (pool_address);
    CREATE TABLE pool_scans (
      id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
      pool_id uuid NOT NULL,
      volume_usd numeric(18,2),
      reserve_in_usd numeric(18,2),
      health_score integer DEFAULT 0,
      flags jsonb DEFAULT '[]'::jsonb,
      scanned_at timestamp(6) NOT NULL,
      created_at timestamp(6) NOT NULL,
      updated_at timestamp(6) NOT NULL
    );
  SQL
end

def insert_legacy_pool(network:, address:)
  conn = ActiveRecord::Base.connection
  pool_id = conn.select_value(<<~SQL.squish)
    INSERT INTO pools (network_id, pool_address, created_at, updated_at)
    VALUES (#{conn.quote(network)}, #{conn.quote(address)}, TIMESTAMP '2020-01-01 00:00:00', TIMESTAMP '2020-01-01 00:00:00')
    RETURNING id
  SQL
  scan_id = conn.select_value(<<~SQL.squish)
    INSERT INTO pool_scans (pool_id, volume_usd, reserve_in_usd, health_score, flags, scanned_at, created_at, updated_at)
    VALUES (#{conn.quote(pool_id)}, 10, 1000, 70, '[]'::jsonb, TIMESTAMP '2020-01-02 00:00:00', TIMESTAMP '2020-01-02 00:00:00', TIMESTAMP '2020-01-02 00:00:00')
    RETURNING id
  SQL
  conn.execute("UPDATE pools SET latest_scan_id = #{conn.quote(scan_id)} WHERE id = #{conn.quote(pool_id)}")
  pool_id
end

def column?(table, name)
  ActiveRecord::Base.connection.column_exists?(table, name)
end

def assert!(condition, message)
  abort "migration rehearsal failed: #{message}" unless condition
end

def queue
  Redis.new(url: ENV.fetch("REDIS_URL", "redis://localhost:6379/0"))
end

def remember_queue
  redis = queue
  redis.del(QUEUE_KEY)
  redis.rpush(QUEUE_KEY, LEGACY_PAYLOAD)
  redis
end

def assert_queue(redis)
  assert! redis.lrange(QUEUE_KEY, 0, -1) == [LEGACY_PAYLOAD], "queued legacy message changed"
end

original = ActiveRecord::Base.connection_db_config.configuration_hash
redis = remember_queue
shared_name = "rexcheck_migration_shared"
clean_name = "rexcheck_migration_clean"

begin
  recreate(shared_name)
  ActiveRecord::Base.establish_connection(rehearsal_config(shared_name))
  install_legacy_schema
  insert_legacy_pool(network: "eth", address: "SharedAddr")
  migration = AlignPoolIdentityAndObservationTime.new
  migration.migrate(:up)
  assert! column?(:pool_scans, :observed_at), "observed_at missing after up"
  assert! ActiveRecord::Base.connection.select_value("SELECT observed_at FROM pool_scans") == nil, "legacy timestamp was backfilled"
  assert! ActiveRecord::Base.connection.select_value("SELECT scanned_at FROM pool_scans").present?, "legacy scanned_at disappeared"
  insert_legacy_pool(network: "solana", address: "SharedAddr")
  assert_queue(redis)
  error = nil
  begin
    AlignPoolIdentityAndObservationTime.new.migrate(:down)
  rescue ActiveRecord::StatementInvalid => raised
    error = raised
  end
  assert! error, "rollback succeeded while two networks shared an address"
  assert! error.message.match?(/unique|duplicate/i), "rollback failed for an unexpected reason: #{error.message}"
  assert! ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM pools WHERE pool_address = 'SharedAddr'").to_i == 2, "shared rows were deleted"
  assert! column?(:pool_scans, :observed_at), "failed rollback dropped observed_at"
  assert_queue(redis)

  recreate(clean_name)
  ActiveRecord::Base.establish_connection(rehearsal_config(clean_name))
  install_legacy_schema
  insert_legacy_pool(network: "eth", address: "OnlyAddr")
  AlignPoolIdentityAndObservationTime.new.migrate(:up)
  AlignPoolIdentityAndObservationTime.new.migrate(:down)
  assert! !column?(:pool_scans, :observed_at), "clean rollback left observed_at"
  assert! ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM pool_scans").to_i == 1, "clean rollback deleted the scan"
  assert! ActiveRecord::Base.connection.select_value("SELECT scanned_at FROM pool_scans").present?, "clean rollback lost scanned_at"
  default = ActiveRecord::Base.connection.select_value("SELECT column_default FROM information_schema.columns WHERE table_name = 'pool_scans' AND column_name = 'health_score'")
  assert! default.to_s.include?("0"), "health_score default was not restored: #{default.inspect}"
  assert! ActiveRecord::Base.connection.index_exists?(:pools, :pool_address, unique: true, name: "index_pools_on_pool_address"), "address unique index missing after clean rollback"
  assert_queue(redis)
ensure
  ActiveRecord::Base.establish_connection(original)
  ActiveRecord::Base.connection_pool.with_connection do |conn|
    [shared_name, clean_name].each do |name|
      conn.execute("SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = #{conn.quote(name)} AND pid <> pg_backend_pid()")
      conn.execute("DROP DATABASE IF EXISTS #{conn.quote_table_name(name)}")
    end
  end
  queue.del(QUEUE_KEY)
end

puts "identity migration rehearsal passed"
