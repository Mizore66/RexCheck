# frozen_string_literal: true

require_relative "main_fixture_runtime"
row = MainFixture.pool("fresh_eth")
pool = Pool.find_by!(network_id: row["network"], pool_address: row["address"])
MainFixture.write_row(row, observed_at: MainFixture.time("dashboard_recover_observed_at"), clock: "rails_fetch", score: row["score"])
puts "e2e recovered #{pool.reload.latest_scan.observed_at.utc.iso8601}"
