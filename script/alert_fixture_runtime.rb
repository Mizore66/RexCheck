# frozen_string_literal: true

# One synthetic pool for the alerts browser test. Not market data.
module AlertFixture
  NETWORK = "base"
  ADDRESS = "0xe2eRugPool0000000000000000000000000000001"

  module_function

  def pool
    Pool.find_or_create_by_identity!(network_id: NETWORK, pool_address: ADDRESS, pool_name: "RUG / WETH",
                                     base_token_symbol: "RUG", quote_token_symbol: "WETH")
  end

  def attrs(price:, reserve:, trades_m30:)
    {
      "base_token_price_usd" => price.to_s,
      "reserve_in_usd" => reserve.to_s,
      "transactions" => {
        "m5" => { "buys" => trades_m30 / 6, "sells" => trades_m30 / 6 },
        "m15" => { "buys" => trades_m30 / 3, "sells" => trades_m30 / 3 },
        "m30" => { "buys" => trades_m30 / 2, "sells" => trades_m30 - trades_m30 / 2 },
        "h1" => { "buys" => trades_m30, "sells" => trades_m30 },
        "h24" => { "buys" => trades_m30 * 24, "sells" => trades_m30 * 24 }
      }
    }
  end

  def record(at, price:, reserve:, score:, trades_m30: 40)
    ObservationRecorder.record!(
      pool: pool, volume_usd: 410_000, reserve_in_usd: reserve, health_score: score, flags: [],
      observed_at: at, observation_clock: "worker_fetch", processed_at: at,
      attributes: attrs(price: price, reserve: reserve, trades_m30: trades_m30)
    )
  end
end
