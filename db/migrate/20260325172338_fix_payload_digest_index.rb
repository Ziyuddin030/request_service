class FixPayloadDigestIndex < ActiveRecord::Migration[8.1]
  INDEX_NAME = "idx_async_requests_payload_digest_inflight_uniq"

  def change
    remove_index :async_requests, name: INDEX_NAME, if_exists: true

    add_index :async_requests,
              :payload_digest,
              unique: true,
              where: "status IN ('pending','processing')",
              name: INDEX_NAME
  end
end

