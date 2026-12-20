# frozen_string_literal: true

# Someone who wants a pool's alerts by webhook or Telegram. There are no user
# accounts, so the random token in the manage link is the only key to it.
class AlertSubscription < ApplicationRecord
  CHANNELS = %w[webhook telegram].freeze
  STATUSES = %w[active pending disabled].freeze
  # A subscriber that fails this many deliveries in a row is switched off, so a
  # dead endpoint stops costing a job per alert.
  MAX_CONSECUTIVE_FAILURES = 10

  belongs_to :pool
  has_many :alert_deliveries, dependent: :delete_all

  has_secure_token :token, length: 32
  before_validation :assign_signing_secret, on: :create

  validates :channel, inclusion: { in: CHANNELS }
  validates :status, inclusion: { in: STATUSES }
  validates :min_severity, inclusion: { in: PoolAlert::SEVERITIES }
  validates :signing_secret, presence: true
  validate :target_is_usable

  scope :active, -> { where(status: "active") }

  def self.wanting(alert)
    active.where(pool_id: alert.pool_id).select { |sub| sub.wants?(alert) }
  end

  def wants?(alert)
    PoolAlert.severity_rank(alert.severity) >= PoolAlert.severity_rank(min_severity)
  end

  def webhook?
    channel == "webhook"
  end

  def telegram?
    channel == "telegram"
  end

  def pending?
    status == "pending"
  end

  def active?
    status == "active"
  end

  # Telegram deep link: the person presses Start and the bot learns their chat id.
  def telegram_link
    username = Alerts::TelegramClient.bot_username
    return nil unless telegram? && username.present?

    "https://t.me/#{username}?start=#{token}"
  end

  def record_success!
    update!(consecutive_failures: 0, last_error: nil, last_delivered_at: Time.current)
  end

  def record_failure!(error)
    failures = consecutive_failures + 1
    update!(
      consecutive_failures: failures,
      last_error: error.to_s.truncate(200),
      status: failures >= MAX_CONSECUTIVE_FAILURES ? "disabled" : status
    )
  end

  def target_label
    if webhook?
      uri = URI.parse(target.to_s)
      "#{uri.host}#{uri.path.presence && uri.path != '/' ? '/…' : ''}"
    elsif pending?
      "Waiting for you to press Start in Telegram"
    else
      "Telegram chat"
    end
  rescue URI::InvalidURIError
    "Webhook"
  end

  private

  def assign_signing_secret
    self.signing_secret ||= SecureRandom.hex(32)
  end

  def target_is_usable
    if webhook?
      error = Alerts::WebhookUrlPolicy.check(target)
      errors.add(:target, error) if error
    elsif telegram? && active? && target.blank?
      errors.add(:target, "needs a Telegram chat")
    end
  end
end
