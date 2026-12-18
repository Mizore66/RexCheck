# frozen_string_literal: true

# Identity becomes (network_id, pool_address), case-sensitive.
# Rollback cannot restore the address-only unique index once two networks
# share an address: that down migration would fail or require deleting rows.
# Existing rows are kept. observed_at is nullable and is not backfilled.
class AlignPoolIdentityAndObservationTime < ActiveRecord::Migration[8.0]
  def up
    change_column_default :pool_scans, :health_score, from: 0, to: nil

    add_column :pool_scans, :observed_at, :datetime
    add_column :pool_scans, :observation_clock, :string
    add_index :pool_scans, :observed_at

    add_column :pools, :last_refresh_error, :string
    add_column :pools, :last_refresh_failed_at, :datetime

    remove_index :pools, name: "index_pools_on_pool_address"
    add_index :pools, [ :network_id, :pool_address ],
              unique: true,
              name: "index_pools_on_network_id_and_pool_address"
  end

  def down
    remove_index :pools, name: "index_pools_on_network_id_and_pool_address"
    add_index :pools, :pool_address, unique: true, name: "index_pools_on_pool_address"

    remove_column :pools, :last_refresh_failed_at
    remove_column :pools, :last_refresh_error
    remove_index :pool_scans, :observed_at
    remove_column :pool_scans, :observation_clock
    remove_column :pool_scans, :observed_at
    change_column_default :pool_scans, :health_score, from: nil, to: 0
  end
end
