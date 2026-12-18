class PoolScan < ApplicationRecord
  belongs_to :pool

  attr_accessor :pointer_promoted

  validates :scanned_at, presence: true
  validates :health_score, numericality: { in: 0..100 }, allow_nil: true

  scope :recent, -> { order(observed_at: :desc, scanned_at: :desc) }
  scope :danger, -> { where("health_score < ?", 50) }
  scope :warning, -> { where(health_score: 50..79) }
  scope :safe, -> { where(health_score: 80..100) }

  after_create :promote_latest_pointer
  after_create_commit :broadcast_if_current

  def self.band_status(score)
    PoolAssessment.band_status(score)
  end

  def self.promote_latest!(pool, scan)
    return false if scan.observed_at.blank?
    return false unless PoolAssessment.acceptable_score?(scan.health_score)

    sql = sanitize_sql_array([<<~SQL.squish, scan.id, Time.current, pool.id, scan.observed_at, scan.observed_at, scan.created_at, scan.observed_at, scan.created_at, scan.id])
      UPDATE pools
      SET latest_scan_id = ?, updated_at = ?
      WHERE pools.id = ?
        AND NOT EXISTS (
          SELECT 1 FROM pool_scans current_scan
          WHERE current_scan.id = pools.latest_scan_id
            AND (
              current_scan.observed_at > ?
              OR (current_scan.observed_at = ? AND current_scan.created_at > ?)
              OR (
                current_scan.observed_at = ?
                AND current_scan.created_at = ?
                AND current_scan.id::text > ?::text
              )
            )
        )
    SQL
    connection.exec_update(sql, "PoolScan Promote Latest")
    pool.reload
    pool.latest_scan_id == scan.id
  end

  def status
    self.class.band_status(health_score) || "UNKNOWN"
  end

  def recommendation
    PoolAssessment.recommendation_for(self.class.band_status(health_score))
  end

  private

  def promote_latest_pointer
    self.pointer_promoted = self.class.promote_latest!(pool, self)
  end

  def broadcast_if_current
    pool.reload
    return unless pool.latest_scan_id == id

    DashboardBroadcaster.pool_updated(pool)
  end
end
