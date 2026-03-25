module Api
  module V1
    class AsyncRequestsController < BaseController
      def create
        record = AsyncRequests::CreateService.new.call(**async_request_params)
        render json: { id: record.id, status: record.status }, status: :accepted
      end

      def cancel
        record = AsyncRequests::CancelService.new.call(async_request_id: params[:id])
        render json: { id: record.id, status: record.status }, status: :accepted
      end

      private

      def async_request_params
        # `payload` is a JSON object (hash). Strong params requires the nested shape.
        async_request = params.require(:async_request)
        permitted = async_request.permit(:idempotency_key, payload: {})

        {
          idempotency_key: permitted[:idempotency_key],
          payload: permitted[:payload] || {}
        }
      end
    end
  end
end

