class AddPayloadDigestToAsyncRequests < ActiveRecord::Migration[8.1]
  require "digest"
  require "json"

  class AsyncRequestRow < ActiveRecord::Base
    self.table_name = "async_requests"
  end

  def change
    add_column :async_requests, :payload_digest, :string

    reversible do |dir|
      dir.up do
        AsyncRequestRow.reset_column_information

        AsyncRequestRow.where(payload_digest: nil).find_each do |record|
          record.update_columns(
            payload_digest: payload_digest_for(record.payload || {})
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

  private

  def payload_digest_for(payload)
    normalized = deep_normalize(payload || {})
    Digest::SHA256.hexdigest(JSON.generate(normalized))
  end

  def deep_normalize(value)
    case value
    when Hash
      value.to_h.transform_keys(&:to_s).sort_by { |k, _| k }
           .to_h
           .transform_values { |v| deep_normalize(v) }
    when Array
      value.map { |v| deep_normalize(v) }
    else
      value
    end
  end
end

