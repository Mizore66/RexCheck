class Pool < ApplicationRecord
  has_many :pool_scans, dependent: :destroy
  belongs_to :latest_scan, class_name: "PoolScan", optional: true
  has_many :pool_alerts, dependent: :delete_all
  has_many :alert_subscriptions, dependent: :delete_all

  validates :network_id, presence: true
  validates :pool_address, presence: true, uniqueness: { scope: :network_id, case_sensitive: true }

  scope :by_network, ->(network) { where(network_id: network) }
  scope :by_address, ->(address) { where(pool_address: address) }
  scope :by_token_symbol, ->(symbol) {
    where("UPPER(base_token_symbol) = ? OR UPPER(quote_token_symbol) = ?", symbol.upcase, symbol.upcase)
  }

  def self.find_or_create_by_identity!(network_id:, pool_address:, **attrs)
    find_or_create_by!(network_id: network_id, pool_address: pool_address) do |pool|
      attrs.each { |key, value| pool.public_send("#{key}=", value) }
    end
  rescue ActiveRecord::RecordNotUnique
    find_by!(network_id: network_id, pool_address: pool_address)
  rescue ActiveRecord::RecordInvalid
    found = find_by(network_id: network_id, pool_address: pool_address)
    return found if found

    raise
  end

  def self.top_ids_per_network(limit)
    bounded = limit.to_i
    sql = <<~SQL.squish
      SELECT id FROM (
        SELECT pools.id,
               ROW_NUMBER() OVER (
                 PARTITION BY pools.network_id
                 ORDER BY pool_scans.reserve_in_usd DESC NULLS LAST,
                          pool_scans.volume_usd DESC NULLS LAST
               ) AS rn
        FROM pools
        INNER JOIN pool_scans ON pool_scans.id = pools.latest_scan_id
      ) ranked
      WHERE rn <= #{bounded}
    SQL
    connection.select_values(sql)
  end

  def self.find_by_identity(network, address)
    find_by(network_id: network.to_s, pool_address: address.to_s)
  end

  def identity_key
    "#{network_id}:#{pool_address}"
  end

  def dom_token
    "#{network_id}-#{pool_address}".gsub(/[^A-Za-z0-9]+/, "_")
  end

  def current_assessment(at: Time.current)
    PoolAssessment.for_pool(self, at: at)
  end

  def status
    current_assessment.status
  end

  def health_score
    current_assessment.health_score
  end

  def pair_label
    if base_token_symbol.present? && quote_token_symbol.present?
      "#{base_token_symbol}/#{quote_token_symbol}"
    else
      pool_address
    end
  end
end
