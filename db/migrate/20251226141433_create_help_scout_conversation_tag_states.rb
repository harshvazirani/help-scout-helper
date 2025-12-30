# frozen_string_literal: true

class CreateHelpScoutConversationTagStates < ActiveRecord::Migration[8.1]
  def change
    create_table :help_scout_conversation_tag_states do |t|
      t.bigint :conversation_id, null: false
      t.datetime :last_processed_activity_at
      t.string :last_applied_priority_tag
      t.jsonb :last_applied_enhancer_tags, default: []
      t.integer :last_run_status, null: false, default: 0
      t.string :last_error_code
      t.datetime :last_error_at

      t.timestamps
    end

    add_index :help_scout_conversation_tag_states, :conversation_id, unique: true
    add_index :help_scout_conversation_tag_states, [:last_run_status, :last_error_at]
  end
end
