# frozen_string_literal: true

# One command for the reviewer dataset. Same synthetic identities as the main
# fixtures, every row labeled as demo data, no live trade recommendation.
require_relative "main_fixture_runtime"

Pool.update_all(latest_scan_id: nil)
PoolScan.delete_all
Pool.delete_all

MainFixture.data.fetch("pools").each do |key, row|
  next if key == "newcomer"

  named = row.merge("name" => "Demo #{row["name"]}")
  clock = row["score"].nil? ? nil : "demo_seed"
  MainFixture.write_row(named, clock: clock)
end

puts "presentation fixtures seeded"
