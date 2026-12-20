# frozen_string_literal: true

module Alerts
  # Live updates for alerts. A new alert is prepended to the feed on the
  # dashboard and the alerts page, and to the pool's own page.
  module Broadcaster
    module_function

    FEED_STREAM = "alerts_feed"

    def pool_stream(pool)
      "pool_#{pool.dom_token}"
    end

    def alert_created(alert)
      Turbo::StreamsChannel.broadcast_prepend_to(
        FEED_STREAM, target: "alert_feed", partial: "alerts/alert", locals: { alert: alert, live: true }
      )
      Turbo::StreamsChannel.broadcast_prepend_to(
        pool_stream(alert.pool), target: "pool_alerts", partial: "alerts/alert", locals: { alert: alert, compact: true, live: true }
      )
    end

    # Redraws the history chart on the pool page after each new reading.
    def history_updated(pool)
      Turbo::StreamsChannel.broadcast_replace_to(
        pool_stream(pool), target: "pool_history", partial: "pools/history", locals: { history: PoolHistory.new(pool) }
      )
    end
  end
end
