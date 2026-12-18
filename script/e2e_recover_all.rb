# frozen_string_literal: true

require_relative "main_fixture_runtime"
%w[fresh_eth same_address_solana unavailable].each do |key|
  row = MainFixture.pool(key)
  MainFixture.write_row(row, observed_at: MainFixture.time("recover_observed_at"), clock: "rails_fetch", score: row["score"] || 90)
end
puts "e2e recovered all"
