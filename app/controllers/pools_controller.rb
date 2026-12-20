# frozen_string_literal: true

# One pool: its current reading, its history chart, its alerts, and the form
# to subscribe to them.
class PoolsController < ApplicationController
  def show
    @pool = Pool.includes(:latest_scan).find_by_identity(params[:network], params[:address])
    raise ActionController::RoutingError, "Pool not found" unless @pool

    @assessed_at = Time.current
    @assessment = PoolAssessment.for_pool(@pool, at: @assessed_at)
    @history = PoolHistory.new(@pool, at: @assessed_at)
    @subscription = @pool.alert_subscriptions.new(channel: "webhook", min_severity: "warning")
  end
end
