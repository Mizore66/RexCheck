# frozen_string_literal: true

# One detected event on one pool, such as a sudden liquidity drop. Written by
# Alerts::Detector in the same transaction as the observation that triggered
# it. After commit it is shown on the live feed and handed to subscribers.
class PoolAlert < ApplicationRecord
  SEVERITIES = %w[warning critical].freeze
  KINDS = %w[liquidity_drop price_move went_quiet health_downgrade].freeze

  belongs_to :pool
  belongs_to :pool_scan, optional: true
  has_many :alert_deliveries, dependent: :delete_all

  validates :kind, inclusion: { in: KINDS }
  validates :severity, inclusion: { in: SEVERITIES }
  validates :title, :detail, :observed_at, presence: true

  scope :recent, -> { order(observed_at: :desc, created_at: :desc) }

  after_create_commit :publish

  def self.severity_rank(severity)
    SEVERITIES.index(severity.to_s) || -1
  end

  def critical?
    severity == "critical"
  end

  def as_json(*)
    {
      id: id,
      kind: kind,
      severity: severity,
      title: title,
      detail: detail,
      metrics: metrics,
      observed_at: PoolAssessment.iso(observed_at),
      pool: {
        network: pool.network_id,
        address: pool.pool_address,
        name: pool.pool_name
      }
    }
  end

  private

  def publish
    Alerts::Broadcaster.alert_created(self)
    AlertDispatchJob.perform_later(id)
  end
end
