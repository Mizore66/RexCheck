# frozen_string_literal: true

# Publishes the winning assessment after commit. Targets are stable per
# network and address so a second event replaces a row instead of duplicating it.
class DashboardBroadcaster
  def self.pool_updated(pool)
    assessment = PoolAssessment.for_pool(pool, at: Time.current)
    network_key = pool.network_id.to_s.parameterize

    broadcast_surface(pool, assessment, "live", "pools_container", "pool_cards_live")
    if popular?(pool)
      broadcast_surface(pool, assessment, "popular", "pools_container_popular", "pool_cards_popular")
    end
    broadcast_surface(
      pool,
      assessment,
      "network",
      "pools_container_network_#{network_key}",
      "pool_cards_network_#{network_key}"
    )

    Turbo::StreamsChannel.broadcast_replace_to(
      "pools_grid",
      target: "heatmap-#{pool.dom_token}",
      partial: "dashboard/heatmap_cell",
      locals: { pool: pool, assessment: assessment, insert_into: "heatmap_grid" }
    )

    Turbo::StreamsChannel.broadcast_replace_to(
      "pools_grid",
      target: "analyze-pool-#{pool.dom_token}",
      partial: "analyze/pool_card",
      locals: { pool: pool, assessment: assessment, insert_into: "analyze-pools" }
    )

    Turbo::StreamsChannel.broadcast_replace_to(
      "dashboard_stats",
      target: "dashboard_stats_container",
      partial: "dashboard/stats",
      locals: { stats: PoolAssessment.status_counts(at: Time.current) }
    )

    broadcast_history(pool, assessment)
    Alerts::Broadcaster.history_updated(pool)
  end

  def self.broadcast_surface(pool, assessment, surface, row_container, card_container)
    Turbo::StreamsChannel.broadcast_replace_to(
      "pools_grid",
      target: "pool-#{surface}-#{pool.dom_token}",
      partial: "dashboard/pool_row",
      locals: { pool: pool, assessment: assessment, surface: surface, insert_into: row_container }
    )
    Turbo::StreamsChannel.broadcast_replace_to(
      "pools_grid",
      target: "pool-card-#{surface}-#{pool.dom_token}",
      partial: "dashboard/pool_card",
      locals: { pool: pool, assessment: assessment, surface: surface, insert_into: card_container }
    )
  end

  def self.popular?(pool)
    Pool.joins(:latest_scan)
        .order(Arel.sql("pool_scans.reserve_in_usd DESC NULLS LAST, pool_scans.volume_usd DESC NULLS LAST"))
        .limit(24)
        .pluck(:id)
        .include?(pool.id)
  end

  def self.broadcast_history(pool, assessment)
    timestamp = Time.current.utc.strftime("%H:%M:%S")
    label = assessment.fresh? ? assessment.status : assessment.freshness.upcase
    html = <<~HTML.squish
      <p data-telemetry="history">
        <span class="text-slate-600">[#{timestamp} UTC]</span>
        HISTORY #{ERB::Util.html_escape(label)}
        → #{ERB::Util.html_escape(pool.network_id)}
        #{ERB::Util.html_escape(pool.pool_address)}
        <span class="text-slate-500">(historical log, not an extra status count)</span>
      </p>
    HTML
    Turbo::StreamsChannel.broadcast_append_to("telemetry_log", target: "telemetry_log", html: html)
  end
end
