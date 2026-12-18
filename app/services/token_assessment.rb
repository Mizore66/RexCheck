# frozen_string_literal: true

# Aggregates pool assessments for a symbol search.
# Only fresh pools contribute to the current min, max, average, flags, and recommendation.
# A symbol matches base or quote text. It is not a unique asset id.
class TokenAssessment
  def self.aggregate(pools, at:, symbol:, network: nil)
    assessments = pools.map { |pool| PoolAssessment.for_pool(pool, at: at) }
    fresh = assessments.select(&:fresh?)
    stale_count = assessments.count(&:stale?)
    scores = fresh.map(&:health_score)
    average = scores.empty? ? nil : (scores.sum.to_f / scores.size).round
    status = average.nil? ? "UNKNOWN" : PoolAssessment.band_status(average)
    live = fresh.reject { |assessment| assessment.observation_clock == "demo_seed" }
    recommendation = if live.empty?
                       nil
                     else
                       live_average = (live.map(&:health_score).sum.to_f / live.size).round
                       PoolAssessment.recommendation_for(PoolAssessment.band_status(live_average))
                     end

    freshness = if assessments.empty?
                  PoolAssessment::UNAVAILABLE
                elsif fresh.size == assessments.size
                  PoolAssessment::FRESH
                elsif fresh.any?
                  "partial"
                elsif stale_count.positive?
                  PoolAssessment::STALE
                else
                  PoolAssessment::UNAVAILABLE
                end

    coverage = if assessments.empty? || fresh.empty?
                 "none"
               elsif fresh.size == assessments.size
                 "complete"
               else
                 "partial"
               end

    {
      symbol: symbol.to_s.upcase,
      network: network.presence,
      match: "symbol_search",
      freshness: freshness,
      coverage: coverage,
      server_time: PoolAssessment.iso(at),
      pool_count: assessments.size,
      eligible_count: fresh.size,
      excluded_count: assessments.size - fresh.size,
      avg_health_score: average,
      min_health_score: scores.min,
      max_health_score: scores.max,
      overall_status: fresh.empty? ? "UNKNOWN" : status,
      recommendation: recommendation,
      flags: fresh.flat_map(&:flags).tally.sort_by { |_flag, count| -count }.map(&:first),
      networks: fresh.map { |assessment| assessment.pool.network_id }.uniq.sort,
      pools: assessments.map { |assessment| pool_row(assessment) }
                        .sort_by { |row| row[:freshness] == PoolAssessment::FRESH ? -row[:health_score].to_i : 10_000 }
    }
  end

  def self.pool_row(assessment)
    pool = assessment.pool
    {
      pool_address: pool.pool_address,
      network: pool.network_id,
      pair: pool.pair_label,
      freshness: assessment.freshness,
      observed_at: PoolAssessment.iso(assessment.observed_at),
      expires_at: PoolAssessment.iso(assessment.expires_at),
      health_score: assessment.health_score,
      status: assessment.fresh? ? assessment.status : "UNKNOWN",
      recommendation: assessment.recommendation,
      flags: assessment.fresh? ? assessment.flags : [],
      volume_usd: assessment.fresh? ? assessment.volume_usd : nil,
      reserve_in_usd: assessment.fresh? ? assessment.reserve_in_usd : nil,
      historical: assessment.historical,
      eligible: assessment.fresh?
    }
  end
  private_class_method :pool_row
end
