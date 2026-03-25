class CreateAsyncRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :async_requests do |t|
      t.string :idempotency_key, null: false
      t.string :status, null: false, default: "pending"
      t.jsonb :payload
      t.jsonb :response
      t.datetime :processed_at
    end

    add_index :async_requests, :idempotency_key, unique: true
  end
end

