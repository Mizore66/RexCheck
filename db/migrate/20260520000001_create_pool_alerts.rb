# frozen_string_literal: true

# Rug and liquidity alerts.
#
# pool_scans already keeps one row per observation, so it is the history.
# This adds the readings the alert rules need (price and trade activity) and
# three tables: the alerts themselves, who wants to hear about a pool, and a
# record of each delivery attempt so a retried job never sends twice.
class CreatePoolAlerts < ActiveRecord::Migration[8.0]
  def change
    # Prices of new tokens can be 1e-12 dollars, so price is unbounded numeric.
    add_column :pool_scans, :price_usd, :decimal
    # Trade counts from GeckoTerminal's rolling windows (buys + sells).
    add_column :pool_scans, :trades_m5, :integer
    add_column :pool_scans, :trades_m30, :integer
    add_column :pool_scans, :trades_h1, :integer
    add_column :pool_scans, :trades_h24, :integer
    # GeckoTerminal has no last-trade timestamp. This is the latest time a
    # trade is known to have happened, accurate to the window it was seen in.
    add_column :pool_scans, :last_trade_at, :datetime
    add_index :pool_scans, [ :pool_id, :observed_at ]

    create_table :pool_alerts, id: :uuid do |t|
      t.references :pool, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :pool_scan, type: :uuid, null: true, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.string :severity, null: false
      t.string :title, null: false
      t.text :detail, null: false
      t.jsonb :metrics, null: false, default: {}
      t.datetime :observed_at, null: false
      t.timestamps
    end
    add_index :pool_alerts, [ :pool_id, :kind, :observed_at ]
    add_index :pool_alerts, :observed_at
    # One alert per rule per observation, however many times the scan is replayed.
    add_index :pool_alerts, [ :pool_scan_id, :kind ], unique: true

    create_table :alert_subscriptions, id: :uuid do |t|
      t.references :pool, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :channel, null: false
      # Webhook URL, or Telegram chat id once the chat is linked.
      t.string :target
      t.string :status, null: false, default: "active"
      t.string :min_severity, null: false, default: "warning"
      # Signs webhook bodies. The token is the private manage link; there are
      # no accounts, so whoever holds that link manages the subscription.
      t.string :signing_secret, null: false
      t.string :token, null: false
      t.integer :consecutive_failures, null: false, default: 0
      t.string :last_error
      t.datetime :last_delivered_at
      t.timestamps
    end
    add_index :alert_subscriptions, :token, unique: true
    add_index :alert_subscriptions, [ :pool_id, :status ]

    create_table :alert_deliveries, id: :uuid do |t|
      t.references :pool_alert, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :alert_subscription, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.integer :response_code
      t.string :error
      t.datetime :delivered_at
      t.timestamps
    end
    add_index :alert_deliveries, [ :pool_alert_id, :alert_subscription_id ], unique: true, name: "index_alert_deliveries_once"
  end
end
