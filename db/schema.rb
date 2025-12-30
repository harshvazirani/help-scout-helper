# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2025_12_26_141433) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_trgm"

  create_table "help_scout_conversation_tag_states", force: :cascade do |t|
    t.bigint "conversation_id", null: false
    t.datetime "created_at", null: false
    t.jsonb "last_applied_enhancer_tags", default: []
    t.string "last_applied_priority_tag"
    t.datetime "last_error_at"
    t.string "last_error_code"
    t.datetime "last_processed_activity_at"
    t.integer "last_run_status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id"], name: "index_help_scout_conversation_tag_states_on_conversation_id", unique: true
  end

  create_table "help_scout_webhook_deliveries", force: :cascade do |t|
    t.bigint "conversation_id", null: false
    t.datetime "created_at", null: false
    t.string "event_name", null: false
    t.datetime "received_at", null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id"], name: "index_help_scout_webhook_deliveries_on_conversation_id"
    t.index ["received_at"], name: "index_help_scout_webhook_deliveries_on_received_at"
  end
end
