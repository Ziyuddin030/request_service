class AddLeaseTrackingAndFailureMetadata < ActiveRecord::Migration[8.1]
  def change
    add_column :async_requests, :processing_lease_jid, :string
    add_column :async_requests, :failure_attempt_count, :integer, null: false, default: 0
    add_column :async_requests, :last_error_at, :datetime
    add_column :async_requests, :last_error_class, :string
    add_column :async_requests, :retries_exhausted_at, :datetime
  end
end
