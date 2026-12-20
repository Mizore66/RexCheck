class DashboardController < ApplicationController
  def index
    at = Time.current
    @assessed_at = at

    @pools = Pool.includes(:latest_scan)
                 .order(Arel.sql(<<~SQL.squish))
                   (SELECT observed_at FROM pool_scans WHERE pool_scans.id = pools.latest_scan_id) DESC NULLS LAST,
                   pools.created_at DESC
                 SQL
                 .limit(60)

    @popular_pools = Pool.includes(:latest_scan)
                         .joins(:latest_scan)
                         .order("pool_scans.reserve_in_usd DESC, pool_scans.volume_usd DESC")
                         .limit(24)

    @network_tabs = Pool.joins(:latest_scan).distinct.pluck(:network_id).compact.sort
    ranked = Pool.includes(:latest_scan).where(id: Pool.top_ids_per_network(12)).to_a
    @popular_pools_by_network = @network_tabs.index_with do |network|
      ranked.select { |pool| pool.network_id == network }
            .sort_by { |pool| [-(pool.latest_scan&.reserve_in_usd || 0), -(pool.latest_scan&.volume_usd || 0)] }
    end

    @stats = PoolAssessment.status_counts(at: at)
    @alerts = PoolAlert.includes(:pool).recent.limit(6)
  end
end
