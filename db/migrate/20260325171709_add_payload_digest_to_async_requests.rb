class AddPayloadDigestToAsyncRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :async_requests, :payload_digest, :string

    # Backfill using the same canonical digest as the app code to avoid
    # mismatches between old and new rows.
    require_dependency "async_requests/utils/payload_digest"

    reversible do |dir|
      dir.up do
        AsyncRequest.reset_column_information

        AsyncRequest.where(payload_digest: nil).find_each do |record|
          record.update_columns(
            payload_digest: AsyncRequests::Utils::PayloadDigest.call(record.payload || {})
          )
        end
      end
    end

    change_column_null :async_requests, :payload_digest, false

    # Only deduplicate "in-flight" requests. Completed/cancelled/failed requests
    # may create new rows even if payload matches.
    add_index :async_requests,
              :payload_digest,
              unique: true,
              where: "status IN ('pending','processing')",
              name: "idx_async_requests_payload_digest_inflight_uniq"
  end
end

