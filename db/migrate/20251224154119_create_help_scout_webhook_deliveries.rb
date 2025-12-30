# frozen_string_literal: true

class CreateHelpScoutWebhookDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :help_scout_webhook_deliveries do |t|
      t.bigint :conversation_id, null: false
      t.string :event_name, null: false
      t.datetime :received_at, null: false
      t.integer :status, null: false, default: 0

      t.timestamps
    end

    add_index :help_scout_webhook_deliveries, :conversation_id
    add_index :help_scout_webhook_deliveries, :received_at
  end
end
