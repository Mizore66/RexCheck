# The interval the ingestion worker's scheduler was checking a pool at when
# this reading was taken. A reading stays current for that interval plus a
# grace period, so a pool checked every 30 minutes is not called stale after 3.
# Both are null for readings taken without the scheduler (Rails' own refresh).
class AddPollCadenceToPoolScans < ActiveRecord::Migration[8.0]
  def change
    add_column :pool_scans, :poll_interval_seconds, :integer
    add_column :pool_scans, :poll_tier, :string
  end
end
