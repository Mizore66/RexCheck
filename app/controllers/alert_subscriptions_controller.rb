# frozen_string_literal: true

# Subscribe from the pool page, and the private manage page that the
# subscriber reaches through the link with their token in it.
class AlertSubscriptionsController < ApplicationController
  rate_limit to: 10, within: 1.minute, only: [ :create, :test ],
             with: -> { redirect_back fallback_location: board_path, alert: "Too many requests. Try again in a minute." }

  before_action :load_subscription, only: [ :show, :destroy, :test ]

  def create
    pool = Pool.find_by_identity(params[:network], params[:address])
    raise ActionController::RoutingError, "Pool not found" unless pool

    form = params.fetch(:alert_subscription, {}).permit(:channel, :url, :min_severity)
    result = Alerts::Subscribe.call(pool: pool, channel: form[:channel], url: form[:url], min_severity: form[:min_severity])
    if result.ok?
      redirect_to alert_subscription_path(result.subscription.token), notice: "Subscribed. Keep this page's link: it is the only way to manage this subscription."
    else
      redirect_to pool_path(network: pool.network_id, address: pool.pool_address, anchor: "subscribe"),
                  alert: result.error
    end
  end

  def show
    @pool = @subscription.pool
    @deliveries = @subscription.alert_deliveries.includes(:pool_alert).order(created_at: :desc).limit(20)
  end

  def destroy
    pool = @subscription.pool
    @subscription.destroy!
    redirect_to pool_path(network: pool.network_id, address: pool.pool_address), notice: "Unsubscribed. No more alerts for this pool will be sent there."
  end

  # Sends a sample alert straight away, so a subscriber can check the wiring.
  def test
    outcome = Alerts::TestDelivery.call(@subscription)
    if outcome.ok
      redirect_to alert_subscription_path(@subscription.token), notice: "Test alert sent."
    else
      redirect_to alert_subscription_path(@subscription.token), alert: "Test alert failed (#{outcome.error})."
    end
  end

  private

  def load_subscription
    @subscription = AlertSubscription.find_by(token: params[:token].to_s)
    raise ActionController::RoutingError, "Subscription not found" unless @subscription
  end
end
