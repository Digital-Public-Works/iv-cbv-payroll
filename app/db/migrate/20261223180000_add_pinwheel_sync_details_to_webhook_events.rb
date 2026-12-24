class AddPinwheelSyncDetailsToWebhookEvents < ActiveRecord::Migration[8.1]
  # Build the index without blocking webhooks from being recorded.
  disable_ddl_transaction!

  def change
    # The aggregator's own id for the delivery, to ignore one delivered twice.
    add_column :webhook_events, :aggregator_event_id, :string
    add_column :webhook_events, :sync_status, :string
    add_column :webhook_events, :item_count, :integer

    add_index :webhook_events, :aggregator_event_id, unique: true, where: "aggregator_event_id IS NOT NULL", algorithm: :concurrently
  end
end
