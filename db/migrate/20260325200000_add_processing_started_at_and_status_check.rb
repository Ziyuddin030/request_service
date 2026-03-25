class AddProcessingStartedAtAndStatusCheck < ActiveRecord::Migration[8.1]
  def up
    add_column :async_requests, :processing_started_at, :datetime

    execute <<-SQL.squish
      UPDATE async_requests
      SET processing_started_at = updated_at
      WHERE status = 'processing'
    SQL

    add_check_constraint :async_requests,
                         "status IN ('pending','processing','completed','failed','cancelled')",
                         name: "async_requests_status_valid"
  end

  def down
    remove_check_constraint :async_requests, name: "async_requests_status_valid"
    remove_column :async_requests, :processing_started_at
  end
end
