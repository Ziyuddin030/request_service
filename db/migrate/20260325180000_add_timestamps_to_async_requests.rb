class AddTimestampsToAsyncRequests < ActiveRecord::Migration[8.1]
  def up
    add_timestamps :async_requests, null: true

    execute <<-SQL.squish
      UPDATE async_requests
      SET created_at = COALESCE(processed_at, NOW()),
          updated_at = COALESCE(processed_at, NOW())
    SQL

    change_column_null :async_requests, :created_at, false
    change_column_null :async_requests, :updated_at, false
  end

  def down
    remove_timestamps :async_requests
  end
end
