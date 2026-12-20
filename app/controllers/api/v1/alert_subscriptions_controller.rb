# frozen_string_literal: true

module Api
  module V1
    # POST /api/v1/alert_subscriptions
    #   { "network": "eth", "address": "0x...", "channel": "webhook",
    #     "url": "https://example.com/hook", "min_severity": "warning" }
    #   Telegram: "channel": "telegram" and optionally "chat_id". Without a
    #   chat id the response carries a telegram_link to press Start on.
    # DELETE /api/v1/alert_subscriptions/:token
    class AlertSubscriptionsController < ActionController::API
      include ActionController::RateLimiting
      rate_limit to: 10, within: 1.minute, only: :create

      def create
        pool = Pool.find_by_identity(params[:network], params[:address])
        return render json: { error: "Pool not found" }, status: :not_found unless pool

        result = Alerts::Subscribe.call(
          pool: pool,
          channel: params[:channel],
          url: params[:url],
          chat_id: params[:chat_id],
          min_severity: params[:min_severity]
        )
        return render json: { error: result.error }, status: :unprocessable_entity unless result.ok?

        sub = result.subscription
        render status: :created, json: {
          token: sub.token,
          channel: sub.channel,
          status: sub.status,
          min_severity: sub.min_severity,
          signing_secret: sub.webhook? ? sub.signing_secret : nil,
          telegram_link: sub.pending? ? sub.telegram_link : nil,
          manage_url: Alerts::Links.manage_url(sub)
        }
      end

      def destroy
        subscription = AlertSubscription.find_by(token: params[:token].to_s)
        return head :not_found unless subscription

        subscription.destroy!
        head :no_content
      end
    end
  end
end
