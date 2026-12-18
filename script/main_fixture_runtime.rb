# frozen_string_literal: true

# Loads test/fixtures/main_fixtures.json and writes that exact synthetic set.
module MainFixture
  module_function

  def data
    @data ||= JSON.parse(Rails.root.join("test/fixtures/main_fixtures.json").read)
  end

  def pool(key)
    data.fetch("pools").fetch(key)
  end

  def time(key)
    Time.iso8601(data.fetch("times").fetch(key)).utc
  end

  def reset!
    Pool.update_all(latest_scan_id: nil)
    PoolScan.delete_all
    Pool.delete_all
    data.fetch("pools").each do |key, row|
      next if key == "newcomer"

      write_row(row)
    end
  end

  def write_row(row, observed_at: nil, clock: nil, score: nil)
    pool = Pool.find_or_create_by_identity!(
      network_id: row.fetch("network"),
      pool_address: row.fetch("address"),
      pool_name: row["name"],
      base_token_symbol: row["base_token_symbol"],
      quote_token_symbol: row["quote_token_symbol"],
      base_token_address: row["base_token_address"],
      quote_token_address: row["quote_token_address"]
    )
    pool.update!(
      pool_name: row["name"],
      base_token_symbol: row["base_token_symbol"],
      quote_token_symbol: row["quote_token_symbol"]
    )
    chosen_score = score.nil? ? row["score"] : score
    return pool if chosen_score.nil?

    stamp = observed_at || Time.iso8601(row.fetch("observed_at")).utc
    ObservationRecorder.record!(
      pool: pool,
      volume_usd: row.fetch("volume", 1),
      reserve_in_usd: row.fetch("reserve", 1),
      health_score: chosen_score,
      flags: [],
      observed_at: stamp,
      observation_clock: clock || row.fetch("observation_clock"),
      processed_at: stamp
    )
    pool
  end
end
