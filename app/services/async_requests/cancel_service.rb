module AsyncRequests
  class CancelService
    def initialize(async_request_model: AsyncRequest)
      @async_request_model = async_request_model
    end

    def call(async_request_id:)
      record = @async_request_model.find(async_request_id)
      record.update!(status: :cancelled)
      record
    rescue ActiveRecord::RecordNotFound
      raise AsyncRequests::Errors::NotFoundError, "async_request not found"
    end
  end
end

