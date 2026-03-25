module Api
  module V1
    class AsyncRequestsController < BaseController
      def create
        result = AsyncRequests::CreateService.new.call(**async_request_params)
        render json: result.fetch(:data), status: result.fetch(:status)
      end

      def show
        id = parse_async_request_id
        return unless id

        data = AsyncRequests::ShowService.new.call(async_request_id: id)
        unless data
          render json: { error: "not_found", message: "async_request not found" }, status: :not_found
          return
        end

        render json: data, status: :ok
      end

      def cancel
        id = parse_async_request_id
        return unless id

        record = AsyncRequests::CancelService.new.call(async_request_id: id)
        unless record
          render json: { error: "not_found", message: "async_request not found" }, status: :not_found
          return
        end

        render json: { id: record.id, status: record.status }, status: :accepted
      end

      private

      def parse_async_request_id
        Integer(params[:id])
      rescue ArgumentError, TypeError
        render json: { error: "bad_request", message: "Invalid async_request id", details: [] }, status: :bad_request
        nil
      end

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
