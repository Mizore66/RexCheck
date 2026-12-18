# frozen_string_literal: true

# Publishes the winning assessment after commit. Targets are stable per
# network and address so a second event replaces a row instead of duplicating it.
class DashboardBroadcaster
  SURFACES = %w[live popular network].freeze

  def self.pool_updated(pool)
    assessment = PoolAssessment.for_pool(pool, at: Time.current)

    SURFACES.each do |surface|
      Turbo::StreamsChannel.broadcast_replace_to(
        "pools_grid",
        target: "pool-#{surface}-#{pool.dom_token}",
        partial: "dashboard/pool_row",
        locals: { pool: pool, assessment: assessment, surface: surface }
      )
      Turbo::StreamsChannel.broadcast_replace_to(
        "pools_grid",
        target: "pool-card-#{surface}-#{pool.dom_token}",
        partial: "dashboard/pool_card",
        locals: { pool: pool, assessment: assessment, surface: surface }
      )
    end

    Turbo::StreamsChannel.broadcast_replace_to(
      "pools_grid",
      target: "heatmap-#{pool.dom_token}",
      partial: "dashboard/heatmap_cell",
      locals: { pool: pool, assessment: assessment }
    )

    Turbo::StreamsChannel.broadcast_replace_to(
      "pools_grid",
      target: "analyze-pool-#{pool.dom_token}",
      partial: "analyze/pool_card",
      locals: { pool: pool, assessment: assessment }
    )

    Turbo::StreamsChannel.broadcast_replace_to(
      "dashboard_stats",
      target: "dashboard_stats_container",
      partial: "dashboard/stats",
      locals: { stats: PoolAssessment.status_counts(at: Time.current) }
    )

    broadcast_history(pool, assessment)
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
