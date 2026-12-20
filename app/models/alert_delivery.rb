# frozen_string_literal: true

# One alert sent to one subscriber. The unique index on the pair is what stops
# a retried job from sending the same alert twice.
class AlertDelivery < ApplicationRecord
  STATUSES = %w[pending delivered failed skipped].freeze

  belongs_to :pool_alert
  belongs_to :alert_subscription

  validates :status, inclusion: { in: STATUSES }
end
