# frozen_string_literal: true

# Sends one alert to one subscriber. A failed send is retried with growing
# waits (about 3s, 18s, 1m, 4m). After the last attempt the delivery is marked
# failed and counts against the subscription, which is switched off after
# AlertSubscription::MAX_CONSECUTIVE_FAILURES failures in a row.
class AlertDeliveryJob < ApplicationJob
  queue_as :default

  class DeliveryFailed < StandardError; end

  ATTEMPTS = 5

  class_attribute :webhook_notifier, instance_accessor: false
  class_attribute :telegram_client, instance_accessor: false

  retry_on DeliveryFailed, wait: :polynomially_longer, attempts: ATTEMPTS do |job, error|
    job.give_up(error)
  end

  def perform(delivery_id)
    @delivery = AlertDelivery.includes(:alert_subscription, pool_alert: :pool).find_by(id: delivery_id)
    return unless @delivery && @delivery.status == "pending"

    subscription = @delivery.alert_subscription
    return skip!("subscription_#{subscription.status}") unless subscription.active?

    outcome = send_to(subscription, @delivery.pool_alert)
    return skip!(outcome.error) if outcome.error == "telegram_not_configured"

    @delivery.update!(attempts: @delivery.attempts + 1, response_code: outcome.code, error: outcome.error)
    if outcome.ok
      @delivery.update!(status: "delivered", delivered_at: Time.current)
      subscription.record_success!
    else
      raise DeliveryFailed, outcome.error.to_s
    end
  end

  def give_up(error)
    delivery = AlertDelivery.find_by(id: arguments.first)
    return unless delivery

    delivery.update!(status: "failed", error: error.message.truncate(200))
    delivery.alert_subscription.record_failure!(error.message)
    AssessmentLog.emit("alert_delivery_failed", delivery_id: delivery.id, error: error.message.truncate(200))
  end

  private

  def send_to(subscription, alert)
    if subscription.webhook?
      (self.class.webhook_notifier || Alerts::WebhookNotifier.new).deliver(alert, subscription)
    else
      client = self.class.telegram_client || Alerts::TelegramClient.new
      client.send_message(subscription.target, Alerts::TelegramClient.alert_text(alert))
    end
  end

  def skip!(reason)
    @delivery.update!(status: "skipped", error: reason)
    AssessmentLog.emit("alert_delivery_skipped", delivery_id: @delivery.id, reason: reason)
  end
end
