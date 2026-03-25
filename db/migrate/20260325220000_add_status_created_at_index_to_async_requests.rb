class AddStatusCreatedAtIndexToAsyncRequests < ActiveRecord::Migration[8.1]
  def change
    add_index :async_requests, %i[status created_at],
              name: "index_async_requests_on_status_and_created_at"
  end
end
