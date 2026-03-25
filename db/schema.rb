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

ActiveRecord::Schema[8.1].define(version: 2026_03_25_220000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "async_requests", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "failure_attempt_count", default: 0, null: false
    t.string "idempotency_key", null: false
    t.datetime "last_error_at"
    t.string "last_error_class"
    t.jsonb "payload"
    t.string "payload_digest", null: false
    t.datetime "processed_at"
    t.string "processing_lease_jid"
    t.datetime "processing_started_at"
    t.jsonb "response"
    t.datetime "retries_exhausted_at"
    t.string "status", default: "pending", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_async_requests_on_idempotency_key", unique: true
    t.index ["payload_digest"], name: "idx_async_requests_payload_digest_inflight_uniq", unique: true, where: "((status)::text = ANY ((ARRAY['pending'::character varying, 'processing'::character varying])::text[]))"
    t.index ["status", "created_at"], name: "index_async_requests_on_status_and_created_at"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'processing'::character varying, 'completed'::character varying, 'failed'::character varying, 'cancelled'::character varying]::text[])", name: "async_requests_status_valid"
  end
end
