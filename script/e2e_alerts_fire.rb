# frozen_string_literal: true

# The rug: liquidity pulled, price crashed, score into DANGER, at 12:01:30 UTC.
# Jobs run inline so the dispatch and the webhook delivery happen right here,
# as the Solid Queue worker would do in production.
require_relative "alert_fixture_runtime"

ActiveJob::Base.queue_adapter = :inline
AlertFixture.record(Time.utc(2026, 6, 1, 12, 1, 30), price: 0.000910, reserve: 41_000, score: 38)
puts "e2e alert fired: #{AlertFixture.pool.pool_alerts.count} alerts"
