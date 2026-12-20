# frozen_string_literal: true

# Fans one alert out to everyone subscribed to its pool. Each subscriber gets
# its own delivery row and its own job, so one slow webhook cannot hold up the
# others, and the unique (alert, subscription) index means a retried dispatch
# never queues a second send.
class AlertDispatchJob < ApplicationJob
  queue_as :default

  def perform(alert_id)
    alert = PoolAlert.find_by(id: alert_id)
    return unless alert

    AlertSubscription.wanting(alert).each do |subscription|
      delivery = AlertDelivery.create_or_find_by!(pool_alert: alert, alert_subscription: subscription)
      AlertDeliveryJob.perform_later(delivery.id) if delivery.status == "pending"
    end
  end
end
